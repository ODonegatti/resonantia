package com.odonegatti.resonantia.validation;

import com.odonegatti.resonantia.exception.UnsupportedAudioMediaException;
import com.odonegatti.resonantia.model.AudioFormat;
import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockMultipartFile;
import org.springframework.web.multipart.MaxUploadSizeExceededException;

import java.nio.charset.StandardCharsets;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class AudioUploadValidatorTest {

    private final AudioUploadValidator validator = new AudioUploadValidator(1024L * 1024L);

    @Test
    void shouldDetectWavMp3AndOggFromMagicBytes() {
        byte[] wav = "RIFF\u0024\u0000\u0000\u0000WAVEfmt ".getBytes(StandardCharsets.ISO_8859_1);
        byte[] mp3Id3 = new byte[]{'I', 'D', '3', 0x03, 0x00, 0x00};
        byte[] mp3Sync = new byte[]{(byte) 0xFF, (byte) 0xFB, (byte) 0x90, 0x00};
        byte[] ogg = new byte[]{'O', 'g', 'g', 'S', 0x00, 0x02};

        assertThat(validator.detectFormat(wav, wav.length)).isEqualTo(AudioFormat.WAV);
        assertThat(validator.detectFormat(mp3Id3, mp3Id3.length)).isEqualTo(AudioFormat.MP3);
        assertThat(validator.detectFormat(mp3Sync, mp3Sync.length)).isEqualTo(AudioFormat.MP3);
        assertThat(validator.detectFormat(ogg, ogg.length)).isEqualTo(AudioFormat.OGG);
    }

    @Test
    void shouldRejectUnsupportedMagicBytes() {
        byte[] png = new byte[]{(byte) 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A};
        byte[] bogusSync = new byte[]{(byte) 0xFF, (byte) 0xFF, (byte) 0xFF, 0x00};

        assertThatThrownBy(() -> validator.detectFormat(png, png.length))
                .isInstanceOf(UnsupportedAudioMediaException.class);
        assertThatThrownBy(() -> validator.detectFormat(bogusSync, bogusSync.length))
                .isInstanceOf(UnsupportedAudioMediaException.class);
    }

    @Test
    void shouldValidateUploadPreconditionsForEmptyOversizedAndDisallowedExtension() {
        MockMultipartFile empty = new MockMultipartFile("file", "song.mp3", "audio/mpeg", new byte[0]);
        assertThatThrownBy(() -> validator.validateUploadPreconditions(empty))
                .isInstanceOf(IllegalArgumentException.class);

        MockMultipartFile tooLarge = new MockMultipartFile(
                "file", "song.wav", "audio/wav", new byte[1024 * 1024 + 1]
        );
        assertThatThrownBy(() -> validator.validateUploadPreconditions(tooLarge))
                .isInstanceOf(MaxUploadSizeExceededException.class);

        MockMultipartFile exe = new MockMultipartFile("file", "payload.exe", "application/octet-stream", new byte[]{1, 2, 3});
        assertThatThrownBy(() -> validator.validateUploadPreconditions(exe))
                .isInstanceOf(UnsupportedAudioMediaException.class);
    }

    @Test
    void shouldSanitizeFilenameTitleAndArtistSafely() {
        assertThat(validator.sanitizeFilename("../../evil\\cathedral\u0000.mp3", AudioFormat.MP3))
                .isEqualTo("cathedral.mp3");
        assertThat(validator.sanitizeFilename("..", AudioFormat.OGG))
                .isEqualTo("upload.ogg");
        assertThat(validator.sanitizeTitle("  Stained   Glass \n Boss  ", "fallback.wav"))
                .isEqualTo("Stained Glass Boss");
        assertThat(validator.sanitizeTitle("   ", "tracks/nocturne_128bpm.mp3"))
                .isEqualTo("nocturne_128bpm");
        assertThat(validator.sanitizeTitle(null, null))
                .isEqualTo("Untitled Track");
        assertThat(validator.sanitizeArtist("\t\n"))
                .isEqualTo("Unknown Artist");
    }

    @Test
    void shouldNormalizeAndValidateSha256Hex() {
        String upper = "A".repeat(64);
        assertThat(Sha256Validator.normalizeAndValidate("  " + upper + " "))
                .isEqualTo("a".repeat(64));

        assertThatThrownBy(() -> Sha256Validator.normalizeAndValidate("not-a-sha"))
                .isInstanceOf(IllegalArgumentException.class);
        assertThatThrownBy(() -> Sha256Validator.normalizeAndValidate("g".repeat(64)))
                .isInstanceOf(IllegalArgumentException.class);
    }
}
