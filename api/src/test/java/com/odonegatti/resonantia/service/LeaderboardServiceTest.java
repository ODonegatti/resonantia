package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.SubmitRunRequest;
import com.odonegatti.resonantia.dto.SubmitRunResponse;
import com.odonegatti.resonantia.exception.AnalysisConflictException;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.exception.TrackModerationException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.PlayerBestRun;
import com.odonegatti.resonantia.model.RunEntity;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.RunRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.RedisConnectionFailureException;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class LeaderboardServiceTest {

    private static final String SHA = "b".repeat(64);
    private static final Instant NOW = Instant.parse("2026-12-05T22:05:00Z");

    @Mock
    private TrackRepository trackRepository;
    @Mock
    private BeatmapRepository beatmapRepository;
    @Mock
    private AnalysisJobRepository analysisJobRepository;
    @Mock
    private RunRepository runRepository;
    @Mock
    private LeaderboardRedisStore redisStore;

    private LeaderboardService service;

    @BeforeEach
    void setUp() {
        ResonantiaProperties props = new ResonantiaProperties(
                new ResonantiaProperties.HealthProperties(2),
                new ResonantiaProperties.StorageProperties("/data/uploads", 20),
                new ResonantiaProperties.RedisProperties(
                        "resonantia:tracks:stream", "audio-workers", "resonantia:tracks:dlq",
                        86_400, 86_400, 3_600
                ),
                new ResonantiaProperties.SseProperties(300_000, 15_000),
                new ResonantiaProperties.RateLimitProperties(true, 5, 30, 60, true),
                new ResonantiaProperties.LeaderboardProperties(20, 100, 60),
                new ResonantiaProperties.RunsProperties(512)
        );
        service = new LeaderboardService(
                trackRepository, beatmapRepository, analysisJobRepository,
                runRepository, redisStore, new ObjectMapper().findAndRegisterModules(), props
        );
    }

    @Test
    void shouldSubmitRunAndReturnAtomicRedisRankWhenCacheIsWarm() {
        UUID runId = UUID.randomUUID();
        when(beatmapRepository.existsByTrackSha256(SHA)).thenReturn(true);
        RunEntity persisted = new RunEntity(
                runId, SHA, "ODonegatti", 80_000, new BigDecimal("96.40"), 95, 80, 12, 3, "{\"offsetMs\":5}", NOW
        );
        when(runRepository.insert(any(RunEntity.class))).thenReturn(persisted);
        when(redisStore.updateIfWarm(SHA, persisted))
                .thenReturn(new LeaderboardRedisStore.AtomicUpdateResult(true, false, true, 80_000, 2L));

        SubmitRunResponse resp = service.submitRun(SHA, new SubmitRunRequest(
                "ODonegatti", 80_000, new BigDecimal("96.4"), 95, 80, 12, 3, Map.of("offsetMs", 5)
        ));

        assertThat(resp.runId()).isEqualTo(runId);
        assertThat(resp.rank()).isEqualTo(2L);
        assertThat(resp.bestScore()).isEqualTo(80_000);
        assertThat(resp.personalBest()).isTrue();
        verify(runRepository, never()).findAllPlayerBestRuns(any());
    }

    @Test
    void shouldWarmCompleteLeaderboardFromPostgresWhenCacheWasColdOnSubmit() {
        UUID runId = UUID.randomUUID();
        when(beatmapRepository.existsByTrackSha256(SHA)).thenReturn(true);
        RunEntity persisted = new RunEntity(
                runId, SHA, "Challenger", 50_000, new BigDecimal("88.00"), 40, 40, 10, 5, null, NOW
        );
        when(runRepository.insert(any(RunEntity.class))).thenReturn(persisted);
        when(redisStore.updateIfWarm(SHA, persisted))
                .thenReturn(LeaderboardRedisStore.AtomicUpdateResult.coldCache());

        List<PlayerBestRun> fullRanking = List.of(
                new PlayerBestRun(UUID.randomUUID(), SHA, "Leader", 99_000, new BigDecimal("99.50"), 180, NOW),
                new PlayerBestRun(runId, SHA, "Challenger", 50_000, new BigDecimal("88.00"), 40, NOW)
        );
        when(runRepository.findAllPlayerBestRuns(SHA)).thenReturn(fullRanking);

        SubmitRunResponse resp = service.submitRun(SHA, new SubmitRunRequest(
                "Challenger", 50_000, new BigDecimal("88.00"), 40, 40, 10, 5, null
        ));

        assertThat(resp.rank()).isEqualTo(2L);
        assertThat(resp.bestScore()).isEqualTo(50_000);
        assertThat(resp.personalBest()).isTrue();
        verify(redisStore).warmLeaderboard(SHA, fullRanking);
    }

    @Test
    void shouldRejectRunWhenBeatmapNotReadyOrTelemetryExceedsLimit() {
        UUID jobId = UUID.randomUUID();
        when(beatmapRepository.existsByTrackSha256(SHA)).thenReturn(false);
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.of(
                new AnalysisJobEntity(jobId, SHA, AnalysisJobStatus.PROCESSING, 1, "w1", "1-0", null, null, null, NOW, NOW, null)
        ));

        SubmitRunRequest validReq = new SubmitRunRequest(
                "Knight", 10_000, new BigDecimal("90.00"), 20, 15, 5, 0, null
        );
        assertThatThrownBy(() -> service.submitRun(SHA, validReq))
                .isInstanceOf(AnalysisConflictException.class);

        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(trackRepository.existsBySha256(SHA)).thenReturn(false);
        assertThatThrownBy(() -> service.submitRun(SHA, validReq))
                .isInstanceOf(ResourceNotFoundException.class);

        when(beatmapRepository.existsByTrackSha256(SHA)).thenReturn(true);
        SubmitRunRequest hugeTelemetry = new SubmitRunRequest(
                "Knight", 10_000, new BigDecimal("90.00"), 20, 15, 5, 0,
                Map.of("blob", "x".repeat(600))
        );
        assertThatThrownBy(() -> service.submitRun(SHA, hugeTelemetry))
                .isInstanceOf(IllegalArgumentException.class)
                .hasMessageContaining("telemetryJson exceeds");
    }

    @Test
    void shouldHandleLeaderboardMissWarmupBypassAndPaginationBounds() {
        when(redisStore.readPageIfWarm(SHA, 0, 2)).thenReturn(Optional.empty());
        when(trackRepository.isApprovedBySha256(SHA)).thenReturn(true);
        List<PlayerBestRun> all = List.of(
                new PlayerBestRun(UUID.randomUUID(), SHA, "P1", 90_000, new BigDecimal("98.00"), 100, NOW),
                new PlayerBestRun(UUID.randomUUID(), SHA, "P2", 80_000, new BigDecimal("92.00"), 80, NOW),
                new PlayerBestRun(UUID.randomUUID(), SHA, "P3", 70_000, new BigDecimal("85.00"), 60, NOW)
        );
        when(runRepository.findAllPlayerBestRuns(SHA)).thenReturn(all);

        LeaderboardService.LeaderboardQueryResult miss = service.getLeaderboard(SHA, 0, 2);
        assertThat(miss.cacheStatus()).isEqualTo(BeatmapQueryService.CACHE_MISS);
        assertThat(miss.response().totalPlayers()).isEqualTo(3L);
        assertThat(miss.response().totalPages()).isEqualTo(2);
        assertThat(miss.response().entries()).hasSize(2);
        verify(redisStore).warmLeaderboard(SHA, all);

        when(redisStore.readPageIfWarm(SHA, 1, 2)).thenThrow(new RedisConnectionFailureException("down"));
        when(runRepository.countDistinctPlayers(SHA)).thenReturn(3L);
        when(runRepository.findLeaderboardPage(SHA, 2, 2)).thenReturn(List.of(all.get(2)));

        LeaderboardService.LeaderboardQueryResult bypass = service.getLeaderboard(SHA, 1, 2);
        assertThat(bypass.cacheStatus()).isEqualTo(BeatmapQueryService.CACHE_BYPASS);
        assertThat(bypass.response().entries()).hasSize(1);
        assertThat(bypass.response().entries().get(0).rank()).isEqualTo(3L);

        assertThatThrownBy(() -> service.getLeaderboard(SHA, -1, 20))
                .isInstanceOf(IllegalArgumentException.class);
        assertThatThrownBy(() -> service.getLeaderboard(SHA, 0, 101))
                .isInstanceOf(IllegalArgumentException.class);
    }

    @Test
    void shouldRejectRunAndLeaderboardForPendingOrRejectedTrack() {
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.of(new TrackEntity(
                SHA, "Pending Track", "User", "pending.mp3", "audio/mpeg", 1024L, 120.0, 22050,
                "bb/" + SHA + ".mp3", NOW, ModerationStatus.PENDING_REVIEW, TrackSourceType.COMMUNITY_UPLOAD, null, null, null
        )));
        SubmitRunRequest validReq = new SubmitRunRequest(
                "Knight", 10_000, new BigDecimal("90.00"), 20, 15, 5, 0, null
        );
        assertThatThrownBy(() -> service.submitRun(SHA, validReq))
                .isInstanceOf(TrackModerationException.class);

        when(redisStore.readPageIfWarm(SHA, 0, 20)).thenReturn(Optional.empty());
        when(trackRepository.isApprovedBySha256(SHA)).thenReturn(false);
        assertThatThrownBy(() -> service.getLeaderboard(SHA, 0, 20))
                .isInstanceOf(ResourceNotFoundException.class);
    }
}
