package com.odonegatti.resonantia.validation;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.exception.UnsupportedAudioMediaException;
import com.odonegatti.resonantia.model.AudioFormat;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Component;
import org.springframework.web.multipart.MaxUploadSizeExceededException;
import org.springframework.web.multipart.MultipartFile;

import java.util.Locale;
import java.util.Set;

@Component
public class AudioUploadValidator {

    public static final int MAGIC_HEADER_BYTES = 16;
    public static final int MAX_TITLE_LENGTH = 160;
    public static final int MAX_ARTIST_LENGTH = 160;
    public static final int MAX_FILENAME_LENGTH = 255;

    private static final String DEFAULT_TITLE = "Untitled Track";
    private static final String DEFAULT_ARTIST = "Unknown Artist";
    private static final Set<String> ALLOWED_EXTENSIONS = Set.of("mp3", "wav", "ogg");

    private final long maxUploadSizeBytes;

    @Autowired
    public AudioUploadValidator(ResonantiaProperties properties) {
        this(properties.storage().maxUploadSizeBytes());
    }

    public AudioUploadValidator(long maxUploadSizeBytes) {
        if (maxUploadSizeBytes <= 0) {
            throw new IllegalArgumentException("maxUploadSizeBytes must be > 0");
        }
        this.maxUploadSizeBytes = maxUploadSizeBytes;
    }

    public long getMaxUploadSizeBytes() {
        return maxUploadSizeBytes;
    }

    public void validateUploadPreconditions(MultipartFile file) {
        if (file == null || file.isEmpty() || file.getSize() <= 0) {
            throw new IllegalArgumentException("Audio file must not be empty");
        }
        if (file.getSize() > maxUploadSizeBytes) {
            throw new MaxUploadSizeExceededException(maxUploadSizeBytes);
        }
        validateFilenameExtension(file.getOriginalFilename());
    }

    public void validateByteCount(long sizeBytes) {
        if (sizeBytes <= 0) {
            throw new IllegalArgumentException("Audio file must not be empty");
        }
        if (sizeBytes > maxUploadSizeBytes) {
            throw new MaxUploadSizeExceededException(maxUploadSizeBytes);
        }
    }

    public AudioFormat detectFormat(byte[] header, int length) {
        if (header == null || length <= 0) {
            throw new IllegalArgumentException("Audio file must not be empty");
        }
        int effectiveLength = Math.min(header.length, length);

        if (isWav(header, effectiveLength)) {
            return AudioFormat.WAV;
        }
        if (isOgg(header, effectiveLength)) {
            return AudioFormat.OGG;
        }
        if (isMp3(header, effectiveLength)) {
            return AudioFormat.MP3;
        }

        throw new UnsupportedAudioMediaException(
                "Unsupported audio format; only valid MP3, WAV, and OGG audio files are accepted"
        );
    }

    public String sanitizeFilename(String rawFilename, AudioFormat format) {
        String baseName = extractBaseName(rawFilename);
        String cleaned = stripControlChars(baseName).trim();
        if (cleaned.isEmpty() || ".".equals(cleaned) || "..".equals(cleaned)) {
            return "upload." + format.extension();
        }
        return truncate(cleaned, MAX_FILENAME_LENGTH);
    }

    public String sanitizeTitle(String rawTitle, String originalFilename) {
        String cleaned = cleanMetadata(rawTitle, MAX_TITLE_LENGTH);
        if (!cleaned.isEmpty()) {
            return cleaned;
        }
        String baseName = extractBaseName(originalFilename);
        int dotIndex = baseName.lastIndexOf('.');
        String stem = (dotIndex > 0) ? baseName.substring(0, dotIndex) : baseName;
        String cleanedStem = cleanMetadata(stem, MAX_TITLE_LENGTH);
        return cleanedStem.isEmpty() ? DEFAULT_TITLE : cleanedStem;
    }

    public String sanitizeArtist(String rawArtist) {
        String cleaned = cleanMetadata(rawArtist, MAX_ARTIST_LENGTH);
        return cleaned.isEmpty() ? DEFAULT_ARTIST : cleaned;
    }

    private void validateFilenameExtension(String rawFilename) {
        String baseName = extractBaseName(rawFilename);
        int dotIndex = baseName.lastIndexOf('.');
        if (dotIndex <= 0 || dotIndex == baseName.length() - 1) {
            return;
        }
        String ext = baseName.substring(dotIndex + 1).trim().toLowerCase(Locale.ROOT);
        if (!ALLOWED_EXTENSIONS.contains(ext)) {
            throw new UnsupportedAudioMediaException(
                    "Unsupported audio file extension '." + ext + "'; allowed: .mp3, .wav, .ogg"
            );
        }
    }

    private static boolean isWav(byte[] h, int len) {
        return len >= 12
                && h[0] == 'R' && h[1] == 'I' && h[2] == 'F' && h[3] == 'F'
                && h[8] == 'W' && h[9] == 'A' && h[10] == 'V' && h[11] == 'E';
    }

    private static boolean isOgg(byte[] h, int len) {
        return len >= 4
                && h[0] == 'O' && h[1] == 'g' && h[2] == 'g' && h[3] == 'S';
    }

    private static boolean isMp3(byte[] h, int len) {
        if (len >= 3 && h[0] == 'I' && h[1] == 'D' && h[2] == '3') {
            return true;
        }
        if (len >= 3) {
            int b0 = h[0] & 0xFF;
            int b1 = h[1] & 0xFF;
            int b2 = h[2] & 0xFF;
            boolean syncWord = (b0 == 0xFF) && ((b1 & 0xE0) == 0xE0);
            int versionBits = (b1 >> 3) & 0x03;
            int layerBits = (b1 >> 1) & 0x03;
            int bitrateIndex = (b2 >> 4) & 0x0F;
            int sampleRateIndex = (b2 >> 2) & 0x03;
            return syncWord
                    && versionBits != 0x01
                    && layerBits != 0x00
                    && bitrateIndex != 0x0F
                    && sampleRateIndex != 0x03;
        }
        return false;
    }

    private static String extractBaseName(String rawPath) {
        if (rawPath == null || rawPath.isBlank()) {
            return "";
        }
        String normalized = rawPath.replace('\\', '/');
        int lastSlash = normalized.lastIndexOf('/');
        return (lastSlash >= 0) ? normalized.substring(lastSlash + 1) : normalized;
    }

    private static String cleanMetadata(String raw, int maxLen) {
        if (raw == null) {
            return "";
        }
        String stripped = stripControlChars(raw).replaceAll("\\s+", " ").trim();
        return truncate(stripped, maxLen);
    }

    private static String stripControlChars(String value) {
        StringBuilder sb = new StringBuilder(value.length());
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (!Character.isISOControl(c)) {
                sb.append(c);
            }
        }
        return sb.toString();
    }

    private static String truncate(String value, int maxLen) {
        return value.length() <= maxLen ? value : value.substring(0, maxLen).trim();
    }
}
