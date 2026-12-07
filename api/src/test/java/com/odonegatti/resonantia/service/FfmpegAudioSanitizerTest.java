package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.CdrProperties;
import com.odonegatti.resonantia.exception.AudioSanitizationException;
import com.odonegatti.resonantia.model.AudioFormat;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.http.HttpStatus;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class FfmpegAudioSanitizerTest {

    @TempDir
    Path tempDir;

    private AudioUploadValidator uploadValidator;
    private ObjectMapper objectMapper;
    private CdrProperties defaultProps;

    @BeforeEach
    void setUp() {
        uploadValidator = new AudioUploadValidator(20L * 1024L * 1024L);
        objectMapper = new ObjectMapper();
        defaultProps = CdrProperties.defaults();
    }

    @Test
    void shouldSanitizeValidMp3WithAttachedCoverArtUsingStrictMetadataAndStreamStrippingFlags() throws Exception {
        Path raw = Files.write(tempDir.resolve("raw.mp3"), new byte[]{'I', 'D', '3', 0x03, 0x00, 0x11, 0x22});
        Path clean = tempDir.resolve("clean.mp3");
        List<List<String>> recordedCommands = new ArrayList<>();

        FfmpegAudioSanitizer sanitizer = new FfmpegAudioSanitizer(
                defaultProps,
                uploadValidator,
                objectMapper,
                (cmd, timeout) -> {
                    recordedCommands.add(cmd);
                    if (cmd.get(0).equals("ffprobe")) {
                        return new FfmpegAudioSanitizer.CommandResult(false, 0, """
                                {
                                  "format": {"format_name": "mp3", "duration": "125.4", "bit_rate": "320000"},
                                  "streams": [
                                    {"index": 0, "codec_type": "audio", "codec_name": "mp3", "sample_rate": "44100", "channels": 2, "bit_rate": "320000"},
                                    {"index": 1, "codec_type": "video", "codec_name": "mjpeg", "disposition": {"attached_pic": 1}}
                                  ]
                                }
                                """, "");
                    }
                    Files.write(clean, new byte[]{(byte) 0xFF, (byte) 0xFB, (byte) 0x90, 0x00, 0x01, 0x02});
                    return new FfmpegAudioSanitizer.CommandResult(false, 0, "", "");
                }
        );

        AudioSanitizer.SanitizedAudio res = sanitizer.sanitize(raw, clean, AudioFormat.MP3, 20L * 1024L * 1024L);

        assertThat(res.format()).isEqualTo(AudioFormat.MP3);
        assertThat(res.durationSeconds()).isEqualTo(125.4);
        assertThat(res.sampleRateHz()).isEqualTo(44_100);
        assertThat(res.channels()).isEqualTo(2);
        assertThat(res.sizeBytes()).isEqualTo(6L);

        assertThat(recordedCommands).hasSize(2);
        List<String> ffmpegCmd = recordedCommands.get(1);
        assertThat(ffmpegCmd).containsSequence("-vn", "-sn", "-dn", "-map", "0:a:0", "-map_metadata", "-1", "-id3v2_version", "0", "-fflags", "+bitexact");
        assertThat(ffmpegCmd).contains("-b:a", "256k");
        assertThat(ffmpegCmd).contains("-write_xing", "0");
    }

    @Test
    void shouldRejectContainerMismatchPolyglotAndEmbeddedNonCoverVideoStreams() throws Exception {
        Path raw = Files.write(tempDir.resolve("polyglot.mp3"), new byte[]{'I', 'D', '3', 0x03, 0x00});
        Path clean = tempDir.resolve("clean.mp3");

        FfmpegAudioSanitizer containerMismatchSanitizer = new FfmpegAudioSanitizer(
                defaultProps,
                uploadValidator,
                objectMapper,
                (cmd, timeout) -> new FfmpegAudioSanitizer.CommandResult(false, 0, """
                        {
                          "format": {"format_name": "mov,mp4,m4a,3gp", "duration": "12.0"},
                          "streams": [{"index": 0, "codec_type": "audio", "codec_name": "aac", "sample_rate": "44100", "channels": 2}]
                        }
                        """, "")
        );

        assertThatThrownBy(() -> containerMismatchSanitizer.sanitize(raw, clean, AudioFormat.MP3, 20_000_000L))
                .isInstanceOf(AudioSanitizationException.class)
                .satisfies(ex -> {
                    AudioSanitizationException ase = (AudioSanitizationException) ex;
                    assertThat(ase.getStatus()).isEqualTo(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
                    assertThat(ase.getErrorCode()).isEqualTo("UNSUPPORTED_AUDIO_CONTAINER");
                });

        FfmpegAudioSanitizer videoStreamSanitizer = new FfmpegAudioSanitizer(
                defaultProps,
                uploadValidator,
                objectMapper,
                (cmd, timeout) -> new FfmpegAudioSanitizer.CommandResult(false, 0, """
                        {
                          "format": {"format_name": "ogg", "duration": "12.0"},
                          "streams": [
                            {"index": 0, "codec_type": "audio", "codec_name": "vorbis", "sample_rate": "44100", "channels": 2},
                            {"index": 1, "codec_type": "video", "codec_name": "theora", "disposition": {"attached_pic": 0}}
                          ]
                        }
                        """, "")
        );

        assertThatThrownBy(() -> videoStreamSanitizer.sanitize(raw, clean, AudioFormat.OGG, 20_000_000L))
                .isInstanceOf(AudioSanitizationException.class)
                .satisfies(ex -> {
                    AudioSanitizationException ase = (AudioSanitizationException) ex;
                    assertThat(ase.getStatus()).isEqualTo(HttpStatus.UNPROCESSABLE_ENTITY);
                    assertThat(ase.getErrorCode()).isEqualTo("FORBIDDEN_VIDEO_STREAM");
                });
    }

    @Test
    void shouldRejectSubtitlesDecompressionBombsExcessiveDurationAndTimeouts() throws Exception {
        Path raw = Files.write(tempDir.resolve("bomb.wav"), "RIFF1234WAVEfmt ".getBytes());
        Path clean = tempDir.resolve("clean.wav");

        FfmpegAudioSanitizer subtitleSanitizer = new FfmpegAudioSanitizer(
                defaultProps,
                uploadValidator,
                objectMapper,
                (cmd, timeout) -> new FfmpegAudioSanitizer.CommandResult(false, 0, """
                        {
                          "format": {"format_name": "wav", "duration": "15.0"},
                          "streams": [
                            {"index": 0, "codec_type": "audio", "codec_name": "pcm_s16le", "sample_rate": "44100", "channels": 2},
                            {"index": 1, "codec_type": "data", "codec_name": "bin_data"}
                          ]
                        }
                        """, "")
        );

        assertThatThrownBy(() -> subtitleSanitizer.sanitize(raw, clean, AudioFormat.WAV, 20_000_000L))
                .isInstanceOf(AudioSanitizationException.class)
                .extracting(ex -> ((AudioSanitizationException) ex).getErrorCode())
                .isEqualTo("FORBIDDEN_MEDIA_STREAM");

        FfmpegAudioSanitizer bombSanitizer = new FfmpegAudioSanitizer(
                defaultProps,
                uploadValidator,
                objectMapper,
                (cmd, timeout) -> new FfmpegAudioSanitizer.CommandResult(false, 0, """
                        {
                          "format": {"format_name": "wav", "duration": "300.0"},
                          "streams": [
                            {"index": 0, "codec_type": "audio", "codec_name": "pcm_s16le", "sample_rate": "48000", "channels": 2}
                          ]
                        }
                        """, "")
        );

        assertThatThrownBy(() -> bombSanitizer.sanitize(raw, clean, AudioFormat.WAV, 20L * 1024L * 1024L))
                .isInstanceOf(AudioSanitizationException.class)
                .satisfies(ex -> {
                    AudioSanitizationException ase = (AudioSanitizationException) ex;
                    assertThat(ase.getStatus()).isEqualTo(HttpStatus.PAYLOAD_TOO_LARGE);
                    assertThat(ase.getErrorCode()).isEqualTo("AUDIO_DECOMPRESSION_BOMB");
                });

        FfmpegAudioSanitizer timeoutSanitizer = new FfmpegAudioSanitizer(
                defaultProps,
                uploadValidator,
                objectMapper,
                (cmd, timeout) -> new FfmpegAudioSanitizer.CommandResult(true, -1, "", "")
        );

        assertThatThrownBy(() -> timeoutSanitizer.sanitize(raw, clean, AudioFormat.WAV, 20_000_000L))
                .isInstanceOf(AudioSanitizationException.class)
                .satisfies(ex -> {
                    AudioSanitizationException ase = (AudioSanitizationException) ex;
                    assertThat(ase.getStatus()).isEqualTo(HttpStatus.GATEWAY_TIMEOUT);
                    assertThat(ase.getErrorCode()).isEqualTo("CDR_TIMEOUT");
                });
    }

    @Test
    void shouldClampHighSampleRateAndChannelsAndCleanOutputIfPostCheckFails() throws Exception {
        Path raw = Files.write(tempDir.resolve("hi.ogg"), "OggS0000".getBytes());
        Path clean = tempDir.resolve("clean.ogg");
        AtomicReference<List<String>> encodeCmdRef = new AtomicReference<>();

        FfmpegAudioSanitizer invalidMagicOut = new FfmpegAudioSanitizer(
                defaultProps,
                uploadValidator,
                objectMapper,
                (cmd, timeout) -> {
                    if (cmd.get(0).equals("ffprobe")) {
                        return new FfmpegAudioSanitizer.CommandResult(false, 0, """
                                {
                                  "format": {"format_name": "ogg", "duration": "20.0"},
                                  "streams": [{"index": 0, "codec_type": "audio", "codec_name": "vorbis", "sample_rate": "192000", "channels": 6}]
                                }
                                """, "");
                    }
                    encodeCmdRef.set(cmd);
                    Files.writeString(clean, "<html>malicious</html>");
                    return new FfmpegAudioSanitizer.CommandResult(false, 0, "", "");
                }
        );

        assertThatThrownBy(() -> invalidMagicOut.sanitize(raw, clean, AudioFormat.OGG, 20_000_000L))
                .isInstanceOf(AudioSanitizationException.class);

        assertThat(clean).doesNotExist();
        assertThat(encodeCmdRef.get()).containsSequence("-ar", "48000", "-ac", "2");
    }
}
