package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.exception.AudioStorageException;
import com.odonegatti.resonantia.model.AudioFormat;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import com.odonegatti.resonantia.validation.Sha256Validator;
import jakarta.annotation.PostConstruct;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;
import org.springframework.web.multipart.MultipartFile;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Duration;
import java.time.Instant;
import java.util.HexFormat;
import java.util.UUID;
import java.util.stream.Stream;

@Service
public class AudioStorageService {

    private static final Logger log = LoggerFactory.getLogger(AudioStorageService.class);
    private static final int STREAM_BUFFER_SIZE = 65_536;
    private static final String TEMP_DIR_NAME = ".tmp";
    private static final Duration DEFAULT_STALE_TEMP_AGE = Duration.ofHours(1);

    private final Path storageRoot;
    private final AudioUploadValidator uploadValidator;

    @Autowired
    public AudioStorageService(ResonantiaProperties properties, AudioUploadValidator uploadValidator) {
        this(Path.of(properties.storage().audioDir()), uploadValidator);
    }

    public AudioStorageService(Path storageRoot, AudioUploadValidator uploadValidator) {
        this.storageRoot = storageRoot.toAbsolutePath().normalize();
        this.uploadValidator = uploadValidator;
    }

    public record InspectedUpload(
            String sha256,
            AudioFormat format,
            long sizeBytes,
            String originalFilename,
            String relativeStoragePath
    ) {
    }

    public record StoredUpload(
            String sha256,
            AudioFormat format,
            long sizeBytes,
            String originalFilename,
            String relativeStoragePath
    ) {
    }

    @PostConstruct
    void sweepStaleTempFilesOnStartup() {
        int removed = cleanupStaleTempFiles(DEFAULT_STALE_TEMP_AGE);
        if (removed > 0) {
            log.info("Removed {} stale temporary upload file(s) from {}", removed, storageRoot.resolve(TEMP_DIR_NAME));
        }
    }

    /**
     * Passagem 1 (Zero Disco em AUDIO_STORAGE_DIR): valida extensão/tamanho, detecta formato via magic bytes
     * e calcula SHA-256 em streaming para habilitar o fast-path de cache hit em memória.
     */
    public InspectedUpload inspectAndHash(MultipartFile file) {
        uploadValidator.validateUploadPreconditions(file);

        MessageDigest digest = newSha256Digest();
        byte[] buffer = new byte[STREAM_BUFFER_SIZE];
        byte[] header = new byte[AudioUploadValidator.MAGIC_HEADER_BYTES];
        int headerBytes = 0;
        long totalBytes = 0;

        try (InputStream in = file.getInputStream()) {
            int read;
            while ((read = in.read(buffer)) != -1) {
                if (headerBytes < header.length) {
                    int copyLen = Math.min(read, header.length - headerBytes);
                    System.arraycopy(buffer, 0, header, headerBytes, copyLen);
                    headerBytes += copyLen;
                }
                totalBytes += read;
                uploadValidator.validateByteCount(totalBytes);
                digest.update(buffer, 0, read);
            }
        } catch (IOException ex) {
            throw new AudioStorageException("Failed to read uploaded audio stream", ex);
        }

        uploadValidator.validateByteCount(totalBytes);
        AudioFormat format = uploadValidator.detectFormat(header, headerBytes);
        String sha256 = HexFormat.of().formatHex(digest.digest());
        String originalFilename = uploadValidator.sanitizeFilename(file.getOriginalFilename(), format);
        String relativePosixPath = buildCanonicalRelativePath(sha256, format);

        return new InspectedUpload(sha256, format, totalBytes, originalFilename, relativePosixPath);
    }

    /**
     * Passagem 2 (Escrita Atômica): grava em AUDIO_STORAGE_DIR/.tmp/<uuid>.tmp recalculando SHA-256
     * e promove atomicamente via ATOMIC_MOVE para <sha2>/<sha256>.<ext> antes de gravar no banco/stream.
     */
    public String storeAtomically(MultipartFile file, InspectedUpload inspected) {
        String sha256 = Sha256Validator.normalizeAndValidate(inspected.sha256());
        String relativePosixPath = buildCanonicalRelativePath(sha256, inspected.format());
        Path targetPath = resolveConfinedPath(relativePosixPath);
        Path tempDir = resolveConfinedPath(TEMP_DIR_NAME);
        Path tempFile = tempDir.resolve("upload-" + UUID.randomUUID() + ".tmp");

        try {
            Files.createDirectories(tempDir);
            Files.createDirectories(targetPath.getParent());
            writeVerifiedTempFile(file, inspected.sha256(), tempFile);
            moveAtomicallyIfAbsent(tempFile, targetPath);
            return relativePosixPath;
        } catch (IOException ex) {
            throw new AudioStorageException("Failed to persist uploaded audio atomically", ex);
        } finally {
            deleteTempQuietly(tempFile);
        }
    }

    /**
     * Passagem 2 + CDR: grava upload bruto em arquivo temporário, aplica reconstrução CDR (`ffprobe` + `ffmpeg`),
     * descarta o bruto imediatamente e promove o arquivo sanitizado para `<cleanSha2>/<cleanSha256>.<ext>`.
     */
    public StoredUpload storeSanitizedAtomically(
            MultipartFile file,
            InspectedUpload inspected,
            AudioSanitizer sanitizer
    ) {
        if (sanitizer == null) {
            String path = storeAtomically(file, inspected);
            return new StoredUpload(
                    inspected.sha256(),
                    inspected.format(),
                    inspected.sizeBytes(),
                    inspected.originalFilename(),
                    path
            );
        }

        String rawSha256 = Sha256Validator.normalizeAndValidate(inspected.sha256());
        Path tempDir = resolveConfinedPath(TEMP_DIR_NAME);
        UUID opId = UUID.randomUUID();
        Path rawTempFile = tempDir.resolve("raw-" + opId + "." + inspected.format().extension() + ".tmp");
        Path cleanTempFile = tempDir.resolve("cdr-" + opId + "." + inspected.format().extension() + ".tmp");

        try {
            Files.createDirectories(tempDir);
            writeVerifiedTempFile(file, rawSha256, rawTempFile);

            sanitizer.sanitize(
                    rawTempFile,
                    cleanTempFile,
                    inspected.format(),
                    uploadValidator.getMaxUploadSizeBytes()
            );
            deleteTempQuietly(rawTempFile);

            VerifiedFileDigest cleanDigest = hashCleanTempFile(cleanTempFile);
            String cleanRelativePath = buildCanonicalRelativePath(cleanDigest.sha256(), inspected.format());
            Path targetPath = resolveConfinedPath(cleanRelativePath);
            Files.createDirectories(targetPath.getParent());
            moveAtomicallyIfAbsent(cleanTempFile, targetPath);

            return new StoredUpload(
                    cleanDigest.sha256(),
                    inspected.format(),
                    cleanDigest.sizeBytes(),
                    inspected.originalFilename(),
                    cleanRelativePath
            );
        } catch (IOException ex) {
            throw new AudioStorageException("Failed to sanitize and store uploaded audio atomically", ex);
        } finally {
            deleteTempQuietly(rawTempFile);
            deleteTempQuietly(cleanTempFile);
        }
    }

    private record VerifiedFileDigest(String sha256, long sizeBytes) {
    }

    private void writeVerifiedTempFile(MultipartFile file, String expectedSha256, Path tempFile) throws IOException {
        String normalizedExpected = Sha256Validator.normalizeAndValidate(expectedSha256);
        MessageDigest digest = newSha256Digest();
        byte[] buffer = new byte[STREAM_BUFFER_SIZE];
        long writtenBytes = 0;

        try (InputStream in = file.getInputStream();
             OutputStream out = Files.newOutputStream(
                     tempFile,
                     StandardOpenOption.CREATE_NEW,
                     StandardOpenOption.WRITE
             )) {
            int read;
            while ((read = in.read(buffer)) != -1) {
                writtenBytes += read;
                uploadValidator.validateByteCount(writtenBytes);
                digest.update(buffer, 0, read);
                out.write(buffer, 0, read);
            }
            out.flush();
        }

        String actualSha256 = HexFormat.of().formatHex(digest.digest());
        if (!normalizedExpected.equals(actualSha256)) {
            throw new AudioStorageException(
                    "Uploaded audio stream changed during storage write (SHA-256 mismatch)"
            );
        }
    }

    private VerifiedFileDigest hashCleanTempFile(Path cleanTempFile) throws IOException {
        MessageDigest digest = newSha256Digest();
        byte[] buffer = new byte[STREAM_BUFFER_SIZE];
        long sizeBytes = 0L;
        try (InputStream in = Files.newInputStream(cleanTempFile)) {
            int read;
            while ((read = in.read(buffer)) != -1) {
                sizeBytes += read;
                uploadValidator.validateByteCount(sizeBytes);
                digest.update(buffer, 0, read);
            }
        }
        uploadValidator.validateByteCount(sizeBytes);
        return new VerifiedFileDigest(HexFormat.of().formatHex(digest.digest()), sizeBytes);
    }

    private void moveAtomicallyIfAbsent(Path tempFile, Path targetPath) throws IOException {
        if (Files.isRegularFile(targetPath)) {
            Files.deleteIfExists(tempFile);
            return;
        }
        try {
            Files.move(tempFile, targetPath, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } catch (AtomicMoveNotSupportedException ex) {
            log.debug("ATOMIC_MOVE not supported on filesystem {}; falling back to REPLACE_EXISTING", storageRoot);
            Files.move(tempFile, targetPath, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    private void deleteTempQuietly(Path tempFile) {
        try {
            Files.deleteIfExists(tempFile);
        } catch (IOException cleanupEx) {
            log.warn("Failed to remove temporary upload file {}: {}", tempFile, cleanupEx.getMessage());
        }
    }

    public Path resolveConfinedPath(String relativePosixPath) {
        if (relativePosixPath == null || relativePosixPath.isBlank()) {
            throw new IllegalArgumentException("Storage path must not be blank");
        }
        String normalizedInput = relativePosixPath.trim();
        if (normalizedInput.startsWith("/") || normalizedInput.startsWith("\\")
                || normalizedInput.contains("..")
                || normalizedInput.contains("\0")) {
            throw new IllegalArgumentException("Invalid relative storage path: " + relativePosixPath);
        }
        Path resolved = storageRoot.resolve(normalizedInput.replace('\\', '/')).normalize();
        if (!resolved.startsWith(storageRoot) || resolved.equals(storageRoot)) {
            throw new IllegalArgumentException("Storage path escapes root directory: " + relativePosixPath);
        }
        return resolved;
    }

    public int cleanupStaleTempFiles(Duration maxAge) {
        Path tempDir = storageRoot.resolve(TEMP_DIR_NAME).normalize();
        if (!Files.isDirectory(tempDir)) {
            return 0;
        }
        Instant cutoff = Instant.now().minus(maxAge);
        int deleted = 0;
        try (Stream<Path> entries = Files.list(tempDir)) {
            for (Path entry : entries.toList()) {
                if (Files.isRegularFile(entry) && entry.getFileName().toString().endsWith(".tmp")) {
                    Instant lastModified = Files.getLastModifiedTime(entry).toInstant();
                    if (lastModified.isBefore(cutoff) && Files.deleteIfExists(entry)) {
                        deleted++;
                    }
                }
            }
        } catch (IOException ex) {
            log.warn("Failed to sweep stale temp files in {}: {}", tempDir, ex.getMessage());
        }
        return deleted;
    }

    public boolean deleteConfinedIfExists(String relativePosixPath) {
        if (relativePosixPath == null || relativePosixPath.isBlank()) {
            return false;
        }
        try {
            Path resolved = resolveConfinedPath(relativePosixPath);
            return Files.deleteIfExists(resolved);
        } catch (IllegalArgumentException | IOException ex) {
            log.warn("Failed to remove stored audio file {}: {}", relativePosixPath, ex.getMessage());
            return false;
        }
    }

    public static String buildCanonicalRelativePath(String sha256, AudioFormat format) {
        String normalized = Sha256Validator.normalizeAndValidate(sha256);
        return normalized.substring(0, 2) + "/" + normalized + "." + format.extension();
    }

    private static MessageDigest newSha256Digest() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException ex) {
            throw new IllegalStateException("SHA-256 algorithm unavailable", ex);
        }
    }
}
