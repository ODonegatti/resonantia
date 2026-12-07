package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.CdrProperties;
import com.odonegatti.resonantia.exception.AudioSanitizationException;
import com.odonegatti.resonantia.model.AudioFormat;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

@Service
public class FfmpegAudioSanitizer implements AudioSanitizer {

    private static final Logger log = LoggerFactory.getLogger(FfmpegAudioSanitizer.class);
    private static final int MAX_CAPTURED_STREAM_BYTES = 1_048_576;
    private static final int TARGET_MAX_SAMPLE_RATE_HZ = 48_000;
    private static final int TARGET_MAX_CHANNELS = 2;
    private static final double MIN_DURATION_SECONDS = 0.05;
    private static final Set<String> OGG_AUDIO_CODECS = Set.of("vorbis", "opus", "flac");

    @FunctionalInterface
    interface ProcessExecutor {
        CommandResult execute(List<String> command, int timeoutSeconds) throws IOException, InterruptedException;
    }

    record CommandResult(boolean timedOut, int exitCode, String stdout, String stderr) {
    }

    record ProbeSummary(double durationSeconds, int sampleRateHz, int channels, long bitRateBps) {
    }

    private final CdrProperties properties;
    private final AudioUploadValidator uploadValidator;
    private final ObjectMapper objectMapper;
    private final ProcessExecutor processExecutor;

    @Autowired
    public FfmpegAudioSanitizer(
            CdrProperties properties,
            AudioUploadValidator uploadValidator,
            ObjectMapper objectMapper
    ) {
        this(properties, uploadValidator, objectMapper, FfmpegAudioSanitizer::runProcess);
    }

    FfmpegAudioSanitizer(
            CdrProperties properties,
            AudioUploadValidator uploadValidator,
            ObjectMapper objectMapper,
            ProcessExecutor processExecutor
    ) {
        this.properties = properties;
        this.uploadValidator = uploadValidator;
        this.objectMapper = objectMapper;
        this.processExecutor = processExecutor;
    }

    @Override
    public SanitizedAudio sanitize(
            Path rawInputFile,
            Path cleanOutputFile,
            AudioFormat expectedFormat,
            long maxOutputBytes
    ) {
        if (!Files.isRegularFile(rawInputFile)) {
            throw new AudioSanitizationException(
                    HttpStatus.BAD_REQUEST,
                    "MISSING_RAW_AUDIO",
                    "Raw upload temporary file does not exist"
            );
        }

        if (!properties.enabled()) {
            return passthroughWithoutReencode(rawInputFile, cleanOutputFile, expectedFormat, maxOutputBytes);
        }

        ProbeSummary probe = inspectWithFfprobe(rawInputFile, expectedFormat, maxOutputBytes);

        int outSampleRate = Math.min(probe.sampleRateHz(), TARGET_MAX_SAMPLE_RATE_HZ);
        int outChannels = Math.min(probe.channels(), TARGET_MAX_CHANNELS);

        List<String> ffmpegCommand = buildSanitizeCommand(
                rawInputFile,
                cleanOutputFile,
                expectedFormat,
                probe,
                outSampleRate,
                outChannels
        );

        CommandResult encodeResult = runExternal(ffmpegCommand, properties.encodeTimeoutSeconds(), "ffmpeg");
        if (encodeResult.timedOut()) {
            deleteQuietly(cleanOutputFile);
            throw new AudioSanitizationException(
                    HttpStatus.GATEWAY_TIMEOUT,
                    "CDR_TIMEOUT",
                    "Audio sanitization exceeded time budget"
            );
        }
        if (encodeResult.exitCode() != 0) {
            deleteQuietly(cleanOutputFile);
            log.warn("ffmpeg CDR rejected {} upload (rc={}): {}", expectedFormat, encodeResult.exitCode(), abbreviate(encodeResult.stderr()));
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "MALICIOUS_OR_CORRUPT_AUDIO",
                    "Uploaded file could not be safely reconstructed as clean audio"
            );
        }

        long sanitizedSize = verifyCleanOutput(cleanOutputFile, expectedFormat, maxOutputBytes);
        return new SanitizedAudio(expectedFormat, probe.durationSeconds(), outSampleRate, outChannels, sanitizedSize);
    }

    private ProbeSummary inspectWithFfprobe(Path rawInputFile, AudioFormat expectedFormat, long maxOutputBytes) {
        List<String> probeCommand = List.of(
                properties.ffprobeBinary(),
                "-v", "error",
                "-show_entries",
                "format=format_name,duration,size:stream=index,codec_type,codec_name,channels,sample_rate,bit_rate,duration:stream_disposition=attached_pic",
                "-of", "json",
                rawInputFile.toAbsolutePath().toString()
        );

        CommandResult probeResult = runExternal(probeCommand, properties.probeTimeoutSeconds(), "ffprobe");
        if (probeResult.timedOut()) {
            throw new AudioSanitizationException(
                    HttpStatus.GATEWAY_TIMEOUT,
                    "CDR_TIMEOUT",
                    "Audio inspection timed out"
            );
        }
        if (probeResult.exitCode() != 0 || probeResult.stdout().isBlank()) {
            log.warn("ffprobe rejected {} upload (rc={}): {}", expectedFormat, probeResult.exitCode(), abbreviate(probeResult.stderr()));
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "MALICIOUS_OR_CORRUPT_AUDIO",
                    "Uploaded file failed structural audio verification"
            );
        }

        JsonNode root;
        try {
            root = objectMapper.readTree(probeResult.stdout());
        } catch (IOException ex) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "MALICIOUS_OR_CORRUPT_AUDIO",
                    "Audio container metadata could not be parsed safely",
                    ex
            );
        }

        JsonNode formatNode = root.path("format");
        String formatName = formatNode.path("format_name").asText("").trim().toLowerCase(Locale.ROOT);
        if (!matchesExpectedContainer(formatName, expectedFormat)) {
            throw new AudioSanitizationException(
                    HttpStatus.UNSUPPORTED_MEDIA_TYPE,
                    "UNSUPPORTED_AUDIO_CONTAINER",
                    "Container format mismatch: expected " + expectedFormat.extension() + " audio"
            );
        }

        JsonNode streamsNode = root.path("streams");
        if (!streamsNode.isArray() || streamsNode.isEmpty()) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "INVALID_AUDIO_STREAM_LAYOUT",
                    "Audio file contains no valid media streams"
            );
        }

        JsonNode audioStream = null;
        int audioCount = 0;
        for (JsonNode stream : streamsNode) {
            String codecType = stream.path("codec_type").asText("").trim().toLowerCase(Locale.ROOT);
            switch (codecType) {
                case "audio" -> {
                    audioCount++;
                    audioStream = stream;
                }
                case "video" -> {
                    boolean isAttachedArt = stream.path("disposition").path("attached_pic").asInt(0) == 1;
                    if (!isAttachedArt || expectedFormat == AudioFormat.WAV) {
                        throw new AudioSanitizationException(
                                HttpStatus.UNPROCESSABLE_ENTITY,
                                "FORBIDDEN_VIDEO_STREAM",
                                "Embedded video streams are not permitted in audio uploads"
                        );
                    }
                }
                default -> throw new AudioSanitizationException(
                        HttpStatus.UNPROCESSABLE_ENTITY,
                        "FORBIDDEN_MEDIA_STREAM",
                        "Unsupported embedded stream type '" + codecType + "' rejected by security policy"
                );
            }
        }

        if (audioCount != 1 || audioStream == null) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "INVALID_AUDIO_STREAM_LAYOUT",
                    "Audio file must contain exactly one audio stream"
            );
        }

        String codecName = audioStream.path("codec_name").asText("").trim().toLowerCase(Locale.ROOT);
        if (!matchesExpectedCodec(codecName, expectedFormat)) {
            throw new AudioSanitizationException(
                    HttpStatus.UNSUPPORTED_MEDIA_TYPE,
                    "UNSUPPORTED_AUDIO_CODEC",
                    "Unsupported codec '" + codecName + "' for ." + expectedFormat.extension() + " container"
            );
        }

        int sampleRate = parsePositiveInt(audioStream.path("sample_rate").asText(""));
        if (sampleRate < 8_000 || sampleRate > properties.maxSampleRateHz()) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "INVALID_AUDIO_PARAMETERS",
                    "Audio sample rate must be between 8000 Hz and " + properties.maxSampleRateHz() + " Hz"
            );
        }

        int channels = audioStream.path("channels").asInt(0);
        if (channels < 1 || channels > properties.maxChannels()) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "INVALID_AUDIO_PARAMETERS",
                    "Audio channel count must be between 1 and " + properties.maxChannels()
            );
        }

        double durationSec = parseDurationSeconds(formatNode, audioStream);
        if (durationSec <= MIN_DURATION_SECONDS) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "MALICIOUS_OR_CORRUPT_AUDIO",
                    "Audio stream duration is too short or corrupted"
            );
        }
        if (durationSec > properties.maxDurationSeconds()) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "AUDIO_TOO_LONG",
                    "Audio duration exceeds the maximum allowed limit of " + properties.maxDurationSeconds() + " seconds"
            );
        }

        if (expectedFormat == AudioFormat.WAV) {
            int clampedSr = Math.min(sampleRate, TARGET_MAX_SAMPLE_RATE_HZ);
            int clampedCh = Math.min(channels, TARGET_MAX_CHANNELS);
            double estimatedPcmBytes = durationSec * clampedSr * clampedCh * 2.0 + 44.0;
            if (estimatedPcmBytes > maxOutputBytes) {
                throw new AudioSanitizationException(
                        HttpStatus.PAYLOAD_TOO_LARGE,
                        "AUDIO_DECOMPRESSION_BOMB",
                        "Sanitized WAV stream exceeds maximum allowed file size"
                );
            }
        }

        long bitRateBps = Math.max(
                parsePositiveLong(audioStream.path("bit_rate").asText("")),
                parsePositiveLong(formatNode.path("bit_rate").asText(""))
        );
        return new ProbeSummary(durationSec, sampleRate, channels, bitRateBps);
    }

    List<String> buildSanitizeCommand(
            Path rawInputFile,
            Path cleanOutputFile,
            AudioFormat expectedFormat,
            ProbeSummary probe,
            int outSampleRate,
            int outChannels
    ) {
        List<String> cmd = new ArrayList<>();
        cmd.add(properties.ffmpegBinary());
        cmd.addAll(List.of(
                "-y",
                "-v", "error",
                "-nostdin",
                "-t", String.valueOf(properties.maxDurationSeconds() + 1),
                "-i", rawInputFile.toAbsolutePath().toString(),
                "-vn",
                "-sn",
                "-dn",
                "-map", "0:a:0",
                "-map_metadata", "-1",
                "-id3v2_version", "0",
                "-fflags", "+bitexact",
                "-ar", String.valueOf(outSampleRate),
                "-ac", String.valueOf(outChannels)
        ));

        switch (expectedFormat) {
            case MP3 -> {
                String bitrate = (probe.durationSeconds() <= 360.0 && probe.bitRateBps() >= 224_000L) ? "256k" : "192k";
                cmd.addAll(List.of("-f", "mp3", "-c:a", "libmp3lame", "-b:a", bitrate, "-write_xing", "0"));
            }
            case OGG -> cmd.addAll(List.of("-f", "ogg", "-c:a", "libvorbis", "-q:a", "6"));
            case WAV -> cmd.addAll(List.of("-f", "wav", "-c:a", "pcm_s16le"));
        }

        cmd.add(cleanOutputFile.toAbsolutePath().toString());
        return cmd;
    }

    private long verifyCleanOutput(Path cleanOutputFile, AudioFormat expectedFormat, long maxOutputBytes) {
        if (!Files.isRegularFile(cleanOutputFile)) {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "MALICIOUS_OR_CORRUPT_AUDIO",
                    "Sanitized audio output file was not created"
            );
        }

        long sizeBytes;
        try {
            sizeBytes = Files.size(cleanOutputFile);
        } catch (IOException ex) {
            throw new AudioSanitizationException(
                    HttpStatus.INTERNAL_SERVER_ERROR,
                    "CDR_IO_ERROR",
                    "Failed to inspect sanitized audio output",
                    ex
            );
        }

        if (sizeBytes <= 0L) {
            deleteQuietly(cleanOutputFile);
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "MALICIOUS_OR_CORRUPT_AUDIO",
                    "Sanitized audio stream produced zero bytes"
            );
        }
        if (sizeBytes > maxOutputBytes) {
            deleteQuietly(cleanOutputFile);
            throw new AudioSanitizationException(
                    HttpStatus.PAYLOAD_TOO_LARGE,
                    "AUDIO_DECOMPRESSION_BOMB",
                    "Reconstructed audio file exceeds maximum allowed size"
            );
        }

        byte[] header = new byte[AudioUploadValidator.MAGIC_HEADER_BYTES];
        int read;
        try (InputStream in = Files.newInputStream(cleanOutputFile)) {
            read = in.readNBytes(header, 0, header.length);
        } catch (IOException ex) {
            deleteQuietly(cleanOutputFile);
            throw new AudioSanitizationException(
                    HttpStatus.INTERNAL_SERVER_ERROR,
                    "CDR_IO_ERROR",
                    "Failed to verify sanitized audio magic bytes",
                    ex
            );
        }

        try {
            if (uploadValidator.detectFormat(header, read) != expectedFormat) {
                deleteQuietly(cleanOutputFile);
                throw new AudioSanitizationException(
                        HttpStatus.UNPROCESSABLE_ENTITY,
                        "MALICIOUS_OR_CORRUPT_AUDIO",
                        "Sanitized audio header mismatch"
                );
            }
        } catch (AudioSanitizationException ex) {
            deleteQuietly(cleanOutputFile);
            throw ex;
        } catch (RuntimeException ex) {
            deleteQuietly(cleanOutputFile);
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "MALICIOUS_OR_CORRUPT_AUDIO",
                    "Sanitized audio header mismatch",
                    ex
            );
        }

        return sizeBytes;
    }

    private SanitizedAudio passthroughWithoutReencode(
            Path rawInputFile,
            Path cleanOutputFile,
            AudioFormat expectedFormat,
            long maxOutputBytes
    ) {
        try {
            Files.copy(rawInputFile, cleanOutputFile, StandardCopyOption.REPLACE_EXISTING);
            long sizeBytes = Files.size(cleanOutputFile);
            if (sizeBytes <= 0L || sizeBytes > maxOutputBytes) {
                deleteQuietly(cleanOutputFile);
                throw new AudioSanitizationException(
                        HttpStatus.PAYLOAD_TOO_LARGE,
                        "AUDIO_TOO_LARGE",
                        "Audio file exceeds size bounds"
                );
            }
            return new SanitizedAudio(expectedFormat, 0.0, 44_100, 2, sizeBytes);
        } catch (IOException ex) {
            throw new AudioSanitizationException(
                    HttpStatus.INTERNAL_SERVER_ERROR,
                    "CDR_IO_ERROR",
                    "Failed to copy upload when CDR is disabled",
                    ex
            );
        }
    }

    private CommandResult runExternal(List<String> cmd, int timeoutSeconds, String toolName) {
        try {
            return processExecutor.execute(cmd, timeoutSeconds);
        } catch (InterruptedException ex) {
            Thread.currentThread().interrupt();
            throw new AudioSanitizationException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "CDR_INTERRUPTED",
                    "Audio sanitization interrupted",
                    ex
            );
        } catch (IOException ex) {
            throw new AudioSanitizationException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "CDR_UNAVAILABLE",
                    "Media sanitization binary (" + toolName + ") unavailable",
                    ex
            );
        }
    }

    static CommandResult runProcess(List<String> command, int timeoutSeconds) throws IOException, InterruptedException {
        Process process = new ProcessBuilder(command).start();
        AtomicReference<String> stdoutRef = new AtomicReference<>("");
        AtomicReference<String> stderrRef = new AtomicReference<>("");

        Thread stdoutReader = Thread.startVirtualThread(() -> stdoutRef.set(readBounded(process.getInputStream())));
        Thread stderrReader = Thread.startVirtualThread(() -> stderrRef.set(readBounded(process.getErrorStream())));

        boolean finished = process.waitFor(timeoutSeconds, TimeUnit.SECONDS);
        if (!finished) {
            process.destroyForcibly();
            stdoutReader.join(1_000L);
            stderrReader.join(1_000L);
            return new CommandResult(true, -1, stdoutRef.get(), stderrRef.get());
        }

        stdoutReader.join(2_000L);
        stderrReader.join(2_000L);
        return new CommandResult(false, process.exitValue(), stdoutRef.get(), stderrRef.get());
    }

    private static String readBounded(InputStream input) {
        try (input) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8_192];
            int total = 0;
            int read;
            while ((read = input.read(buf)) != -1) {
                int remaining = MAX_CAPTURED_STREAM_BYTES - total;
                if (remaining > 0) {
                    int writeLen = Math.min(read, remaining);
                    out.write(buf, 0, writeLen);
                    total += writeLen;
                }
            }
            return out.toString(StandardCharsets.UTF_8);
        } catch (IOException ex) {
            return "";
        }
    }

    private static boolean matchesExpectedContainer(String formatName, AudioFormat expectedFormat) {
        if (formatName.isBlank()) {
            return false;
        }
        Set<String> tokens = Set.copyOf(Arrays.stream(formatName.split(","))
                .map(String::trim)
                .filter(s -> !s.isEmpty())
                .toList());
        return switch (expectedFormat) {
            case MP3 -> tokens.contains("mp3");
            case WAV -> tokens.contains("wav");
            case OGG -> tokens.contains("ogg");
        };
    }

    private static boolean matchesExpectedCodec(String codecName, AudioFormat expectedFormat) {
        if (codecName.isBlank()) {
            return false;
        }
        return switch (expectedFormat) {
            case MP3 -> "mp3".equals(codecName) || "mp3float".equals(codecName);
            case WAV -> codecName.startsWith("pcm_");
            case OGG -> OGG_AUDIO_CODECS.contains(codecName);
        };
    }

    private static double parseDurationSeconds(JsonNode formatNode, JsonNode audioStream) {
        for (String candidate : List.of(formatNode.path("duration").asText(""), audioStream.path("duration").asText(""))) {
            if (candidate != null && !candidate.isBlank() && !"N/A".equalsIgnoreCase(candidate)) {
                try {
                    double value = Double.parseDouble(candidate.trim());
                    if (Double.isFinite(value) && value > 0.0) {
                        return value;
                    }
                } catch (NumberFormatException ignored) {
                    // try next candidate
                }
            }
        }
        return -1.0;
    }

    private static int parsePositiveInt(String raw) {
        if (raw == null || raw.isBlank()) {
            return -1;
        }
        try {
            return Integer.parseInt(raw.trim());
        } catch (NumberFormatException ex) {
            return -1;
        }
    }

    private static long parsePositiveLong(String raw) {
        if (raw == null || raw.isBlank()) {
            return -1L;
        }
        try {
            return Long.parseLong(raw.trim());
        } catch (NumberFormatException ex) {
            return -1L;
        }
    }

    private static String abbreviate(String value) {
        if (value == null) {
            return "";
        }
        String singleLine = value.replace('\r', ' ').replace('\n', ' ').trim();
        return singleLine.length() <= 240 ? singleLine : singleLine.substring(0, 240);
    }

    private static void deleteQuietly(Path path) {
        try {
            Files.deleteIfExists(path);
        } catch (IOException ignored) {
            // best effort
        }
    }
}
