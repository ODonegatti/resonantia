package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.dto.TrackCatalogPageResponse;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackCatalogRow;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.junit.jupiter.api.io.TempDir;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.http.MediaType;

import java.math.BigDecimal;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.List;
import java.util.Optional;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoMoreInteractions;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class TrackCatalogServiceTest {

    private static final String SHA = "b".repeat(64);
    private static final Instant NOW = Instant.parse("2026-12-06T20:00:00Z");

    @TempDir
    Path tempDir;

    @Mock
    private TrackRepository trackRepository;

    private AudioStorageService audioStorageService;
    private TrackCatalogService service;

    @BeforeEach
    void setUp() {
        audioStorageService = new AudioStorageService(tempDir, new AudioUploadValidator(20L * 1024 * 1024));
        service = new TrackCatalogService(trackRepository, audioStorageService);
    }

    @Test
    void shouldListAllTracksWithZeroNPlusOnePaginationAndEscapedLikeQuery() {
        TrackCatalogRow row = new TrackCatalogRow(
                SHA,
                "Cathedral Battle",
                "ODonegatti",
                "cathedral.mp3",
                "audio/mpeg",
                1_500_000L,
                142.5,
                new BigDecimal("132.00"),
                4,
                98_500,
                NOW
        );
        when(trackRepository.countCatalogTracks(null)).thenReturn(1L);
        when(trackRepository.findCatalogPage(null, 20, 0)).thenReturn(List.of(row));

        TrackCatalogPageResponse all = service.searchCatalog("   ", 0, 20);
        assertThat(all.query()).isEmpty();
        assertThat(all.totalTracks()).isEqualTo(1L);
        assertThat(all.totalPages()).isEqualTo(1);
        assertThat(all.items()).hasSize(1);
        assertThat(all.items().getFirst().audioUrl()).isEqualTo("/api/tracks/" + SHA + "/audio");
        assertThat(all.items().getFirst().chartUrl()).isEqualTo("/api/tracks/" + SHA + "/chart");
        assertThat(all.items().getFirst().playersCount()).isEqualTo(4);
        assertThat(all.items().getFirst().topScore()).isEqualTo(98_500);

        when(trackRepository.countCatalogTracks("%100\\%\\_vitral%")).thenReturn(0L);
        TrackCatalogPageResponse escaped = service.searchCatalog("  100%_Vitral  ", 0, 10);
        assertThat(escaped.query()).isEqualTo("100%_Vitral");
        assertThat(escaped.totalTracks()).isZero();
        assertThat(escaped.items()).isEmpty();

        verify(trackRepository).countCatalogTracks("%100\\%\\_vitral%");
        verifyNoMoreInteractions(trackRepository);
    }

    @Test
    void shouldRejectInvalidCatalogPaginationParameters() {
        assertThatThrownBy(() -> service.searchCatalog("", -1, 20))
                .isInstanceOf(IllegalArgumentException.class)
                .hasMessageContaining("page");

        assertThatThrownBy(() -> service.searchCatalog("", 0, 0))
                .isInstanceOf(IllegalArgumentException.class)
                .hasMessageContaining("size");

        assertThatThrownBy(() -> service.searchCatalog("", 0, 51))
                .isInstanceOf(IllegalArgumentException.class)
                .hasMessageContaining("size");
    }

    @Test
    void shouldLoadStoredAudioFileWithConfinedPathAndRejectMissingFiles() throws Exception {
        String relPath = "bb/" + SHA + ".mp3";
        Path stored = tempDir.resolve(relPath);
        Files.createDirectories(stored.getParent());
        byte[] payload = "ID3fake-mp3-stream-bytes".getBytes();
        Files.write(stored, payload);

        TrackEntity entity = new TrackEntity(
                SHA, "Cathedral", "Artist", "cathedral.mp3", "audio/mpeg",
                payload.length, 120.0, 44100, relPath, NOW
        );
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.of(entity));

        TrackCatalogService.AudioFileResult result = service.loadTrackAudio(SHA.toUpperCase());
        assertThat(result.path()).isEqualTo(stored);
        assertThat(result.mediaType()).isEqualTo(MediaType.parseMediaType("audio/mpeg"));
        assertThat(result.contentLength()).isEqualTo(payload.length);
        assertThat(result.filename()).isEqualTo("cathedral.mp3");

        Files.delete(stored);
        assertThatThrownBy(() -> service.loadTrackAudio(SHA))
                .isInstanceOf(ResourceNotFoundException.class);

        assertThatThrownBy(() -> service.loadTrackAudio("not-a-sha"))
                .isInstanceOf(IllegalArgumentException.class);
    }

    @Test
    void shouldHidePendingReviewAudioFromPublicButAllowAdminPreview() throws Exception {
        String relPath = "bb/" + SHA + ".mp3";
        Path stored = tempDir.resolve(relPath);
        Files.createDirectories(stored.getParent());
        Files.write(stored, "ID3pending".getBytes());

        TrackEntity pending = new TrackEntity(
                SHA, "Pending", "Artist", "pending.mp3", "audio/mpeg",
                10L, 120.0, 44100, relPath, NOW,
                ModerationStatus.PENDING_REVIEW, TrackSourceType.COMMUNITY_UPLOAD, null, null, null
        );
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.of(pending));

        assertThatThrownBy(() -> service.loadTrackAudio(SHA))
                .isInstanceOf(ResourceNotFoundException.class);

        TrackCatalogService.AudioFileResult adminPreview = service.loadAdminTrackAudio(SHA);
        assertThat(adminPreview.path()).isEqualTo(stored);
    }
}
