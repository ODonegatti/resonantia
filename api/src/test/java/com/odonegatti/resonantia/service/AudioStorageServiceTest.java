package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.exception.AudioStorageException;
import com.odonegatti.resonantia.model.AudioFormat;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.mock.web.MockMultipartFile;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.security.MessageDigest;
import java.time.Duration;
import java.time.Instant;
import java.util.HexFormat;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class AudioStorageServiceTest {

    @TempDir
    Path tempStorageDir;

    private AudioStorageService storageService;

    @BeforeEach
    void setUp() {
        storageService = new AudioStorageService(tempStorageDir, new AudioUploadValidator(1024L * 1024L));
    }

    @Test
    void shouldInspectAndHashWithoutWritingToStorageDirectory() throws Exception {
        byte[] wavBytes = "RIFF\u0024\u0000\u0000\u0000WAVEfmt payload".getBytes(StandardCharsets.ISO_8859_1);
        MockMultipartFile file = new MockMultipartFile("file", "boss-theme.wav", "audio/wav", wavBytes);

        AudioStorageService.InspectedUpload inspected = storageService.inspectAndHash(file);

        String expectedSha = sha256(wavBytes);
        assertThat(inspected.sha256()).isEqualTo(expectedSha);
        assertThat(inspected.format()).isEqualTo(AudioFormat.WAV);
        assertThat(inspected.sizeBytes()).isEqualTo(wavBytes.length);
        assertThat(inspected.originalFilename()).isEqualTo("boss-theme.wav");
        assertThat(inspected.relativeStoragePath())
                .isEqualTo(expectedSha.substring(0, 2) + "/" + expectedSha + ".wav")
                .doesNotContain("\\");

        try (var entries = Files.list(tempStorageDir)) {
            assertThat(entries.toList()).isEmpty();
        }
    }

    @Test
    void shouldStoreAtomicallyInPosixPathAndLeaveTempDirectoryClean() throws Exception {
        byte[] oggBytes = "OggS\u0000\u0002test-audio-stream".getBytes(StandardCharsets.ISO_8859_1);
        MockMultipartFile file = new MockMultipartFile("file", "aria.ogg", "audio/ogg", oggBytes);

        AudioStorageService.InspectedUpload inspected = storageService.inspectAndHash(file);
        String storedRelativePath = storageService.storeAtomically(file, inspected);

        assertThat(storedRelativePath)
                .isEqualTo(inspected.sha256().substring(0, 2) + "/" + inspected.sha256() + ".ogg")
                .doesNotContain("\\");

        Path storedFile = tempStorageDir.resolve(storedRelativePath);
        assertThat(storedFile).isRegularFile();
        assertThat(Files.readAllBytes(storedFile)).isEqualTo(oggBytes);

        Path tmpDir = tempStorageDir.resolve(".tmp");
        try (var tmpEntries = Files.list(tmpDir)) {
            assertThat(tmpEntries.toList()).isEmpty();
        }
    }

    @Test
    void shouldRejectShaMismatchAndCleanTempFileDuringAtomicWrite() throws Exception {
        byte[] mp3Bytes = new byte[]{'I', 'D', '3', 0x03, 0x00, 0x00, 0x11, 0x22};
        MockMultipartFile file = new MockMultipartFile("file", "track.mp3", "audio/mpeg", mp3Bytes);

        AudioStorageService.InspectedUpload forged = new AudioStorageService.InspectedUpload(
                "b".repeat(64),
                AudioFormat.MP3,
                mp3Bytes.length,
                "track.mp3",
                "bb/" + "b".repeat(64) + ".mp3"
        );

        assertThatThrownBy(() -> storageService.storeAtomically(file, forged))
                .isInstanceOf(AudioStorageException.class)
                .hasMessageContaining("SHA-256 mismatch");

        Path tmpDir = tempStorageDir.resolve(".tmp");
        if (Files.isDirectory(tmpDir)) {
            try (var tmpEntries = Files.list(tmpDir)) {
                assertThat(tmpEntries.toList()).isEmpty();
            }
        }
        assertThat(tempStorageDir.resolve("bb/" + "b".repeat(64) + ".mp3")).doesNotExist();
    }

    @Test
    void shouldRejectPathTraversalAttempts() {
        for (String badPath : List.of("../escape.wav", "/etc/passwd", "\\windows\\sys", "ab/../../evil.mp3", "  ")) {
            assertThatThrownBy(() -> storageService.resolveConfinedPath(badPath))
                    .isInstanceOf(IllegalArgumentException.class);
        }
    }

    @Test
    void shouldSweepOnlyStaleTemporaryFiles() throws Exception {
        Path tmpDir = Files.createDirectories(tempStorageDir.resolve(".tmp"));
        Path stale = Files.writeString(tmpDir.resolve("upload-old.tmp"), "stale");
        Path fresh = Files.writeString(tmpDir.resolve("upload-new.tmp"), "fresh");
        Files.setLastModifiedTime(stale, FileTime.from(Instant.now().minus(Duration.ofHours(2))));

        int removed = storageService.cleanupStaleTempFiles(Duration.ofHours(1));

        assertThat(removed).isEqualTo(1);
        assertThat(stale).doesNotExist();
        assertThat(fresh).exists();
    }

    @Test
    void shouldSanitizeRawTempFileAndPromoteReconstructedBytesUnderCleanSha256() throws Exception {
        byte[] rawBytes = new byte[]{'I', 'D', '3', 0x03, 0x00, 0x01, 0x02, 0x03};
        byte[] cleanBytes = new byte[]{(byte) 0xFF, (byte) 0xFB, (byte) 0x90, 0x00, 0x44, 0x55};
        MockMultipartFile file = new MockMultipartFile("file", "dirty.mp3", "audio/mpeg", rawBytes);
        AudioStorageService.InspectedUpload inspected = storageService.inspectAndHash(file);

        AudioSanitizer stubSanitizer = (rawIn, cleanOut, fmt, maxBytes) -> {
            try {
                assertThat(Files.readAllBytes(rawIn)).isEqualTo(rawBytes);
                assertThat(fmt).isEqualTo(AudioFormat.MP3);
                Files.write(cleanOut, cleanBytes);
                return new AudioSanitizer.SanitizedAudio(AudioFormat.MP3, 12.0, 44_100, 2, cleanBytes.length);
            } catch (Exception ex) {
                throw new RuntimeException(ex);
            }
        };

        AudioStorageService.StoredUpload stored = storageService.storeSanitizedAtomically(file, inspected, stubSanitizer);
        String expectedCleanSha = sha256(cleanBytes);

        assertThat(stored.sha256()).isEqualTo(expectedCleanSha);
        assertThat(stored.sha256()).isNotEqualTo(inspected.sha256());
        assertThat(stored.sizeBytes()).isEqualTo(cleanBytes.length);
        assertThat(stored.relativeStoragePath()).isEqualTo(expectedCleanSha.substring(0, 2) + "/" + expectedCleanSha + ".mp3");
        assertThat(Files.readAllBytes(tempStorageDir.resolve(stored.relativeStoragePath()))).isEqualTo(cleanBytes);

        Path tmpDir = tempStorageDir.resolve(".tmp");
        try (var tmpEntries = Files.list(tmpDir)) {
            assertThat(tmpEntries.toList()).isEmpty();
        }
    }

    private static String sha256(byte[] data) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(data));
    }
}
