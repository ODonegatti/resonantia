package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ModerationProperties;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.TrackMetadataResponse;
import com.odonegatti.resonantia.exception.AnalysisConflictException;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;

import java.time.Duration;
import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class BeatmapQueryServiceTest {

    private static final String SHA = "a".repeat(64);
    private static final String CHART_JSON = "{\"schema_version\":\"1.0\",\"bpm\":120}";
    private static final Instant NOW = Instant.parse("2026-12-05T21:50:00Z");

    @Mock
    private StringRedisTemplate redisTemplate;
    @Mock
    private ValueOperations<String, String> valueOps;
    @Mock
    private BeatmapRepository beatmapRepository;
    @Mock
    private TrackRepository trackRepository;
    @Mock
    private AnalysisJobRepository analysisJobRepository;

    private BeatmapQueryService service;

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
                new ResonantiaProperties.RunsProperties(16_384)
        );
        service = new BeatmapQueryService(
                redisTemplate, beatmapRepository, trackRepository, analysisJobRepository, props
        );
    }

    @Test
    void shouldReturnCacheHitDirectlyFromRedisWithoutDatabaseAccess() {
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get("resonantia:chart:" + SHA)).thenReturn(CHART_JSON);

        BeatmapQueryService.ChartLookupResult result = service.getChart(SHA.toUpperCase());

        assertThat(result.chartJson()).isEqualTo(CHART_JSON);
        assertThat(result.cacheStatus()).isEqualTo(BeatmapQueryService.CACHE_HIT);
        verifyNoInteractions(beatmapRepository, analysisJobRepository);
    }

    @Test
    void shouldLoadFromPostgresAndWarmRedisOnCacheMiss() {
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get("resonantia:chart:" + SHA)).thenReturn(null);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.of(CHART_JSON));

        BeatmapQueryService.ChartLookupResult result = service.getChart(SHA);

        assertThat(result.chartJson()).isEqualTo(CHART_JSON);
        assertThat(result.cacheStatus()).isEqualTo(BeatmapQueryService.CACHE_MISS);
        verify(valueOps).set("resonantia:chart:" + SHA, CHART_JSON, Duration.ofSeconds(86_400));
    }

    @Test
    void shouldDegradeGracefullyWithBypassHeaderWhenRedisIsUnavailable() {
        when(redisTemplate.opsForValue()).thenThrow(new RedisConnectionFailureException("down"));
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.of(CHART_JSON));

        BeatmapQueryService.ChartLookupResult result = service.getChart(SHA);

        assertThat(result.chartJson()).isEqualTo(CHART_JSON);
        assertThat(result.cacheStatus()).isEqualTo(BeatmapQueryService.CACHE_BYPASS);
    }

    @Test
    void shouldThrow409WhenAnalysisJobIsActiveAnd404WhenMissing() {
        UUID jobId = UUID.randomUUID();
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get("resonantia:chart:" + SHA)).thenReturn(null);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.of(
                new AnalysisJobEntity(jobId, SHA, AnalysisJobStatus.PROCESSING, 1, "w1", "1-0", null, null, null, NOW, NOW, null)
        ));

        assertThatThrownBy(() -> service.getChart(SHA))
                .isInstanceOf(AnalysisConflictException.class)
                .satisfies(ex -> {
                    AnalysisConflictException conflict = (AnalysisConflictException) ex;
                    assertThat(conflict.getJobId()).isEqualTo(jobId);
                    assertThat(conflict.getStatus()).isEqualTo(AnalysisJobStatus.PROCESSING);
                });

        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.empty());
        assertThatThrownBy(() -> service.getChart(SHA))
                .isInstanceOf(ResourceNotFoundException.class);
    }

    @Test
    void shouldReturnTrackMetadataWithHasChartAndLatestJob() {
        UUID jobId = UUID.randomUUID();
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.of(
                new TrackEntity(SHA, "Rosacea", "Composer", "rosacea.mp3", "audio/mpeg", 50000L, 125.4, 22050, "aa/" + SHA + ".mp3", NOW)
        ));
        when(beatmapRepository.existsByTrackSha256(SHA)).thenReturn(true);
        when(analysisJobRepository.findLatestByTrackSha256(SHA)).thenReturn(Optional.of(
                new AnalysisJobEntity(jobId, SHA, AnalysisJobStatus.COMPLETED, 1, "w1", "1-0", null, null, 310, NOW, NOW, NOW)
        ));

        TrackMetadataResponse meta = service.getTrackMetadata(SHA);

        assertThat(meta.sha256()).isEqualTo(SHA);
        assertThat(meta.hasChart()).isTrue();
        assertThat(meta.latestJobStatus()).isEqualTo(AnalysisJobStatus.COMPLETED);
        assertThat(meta.streamUrl()).isNull();
        assertThat(meta.chartUrl()).isEqualTo("/api/tracks/" + SHA + "/chart");
    }

    @Test
    void shouldBlockPendingChartForPublicAndAllowWithAccessTokenWithoutPublicRedisCache() {
        ChartAccessTokenService tokenService = new ChartAccessTokenService(
                new ModerationProperties(true, true, 50, "secret-key-test", 3600L)
        );
        BeatmapQueryService moderatedService = new BeatmapQueryService(
                redisTemplate,
                beatmapRepository,
                trackRepository,
                analysisJobRepository,
                new ResonantiaProperties(
                        new ResonantiaProperties.HealthProperties(2),
                        new ResonantiaProperties.StorageProperties("/data/uploads", 20),
                        new ResonantiaProperties.RedisProperties("s", "g", "d", 86_400, 86_400, 3_600),
                        new ResonantiaProperties.SseProperties(300_000, 15_000),
                        new ResonantiaProperties.RateLimitProperties(true, 5, 30, 60, true),
                        new ResonantiaProperties.LeaderboardProperties(20, 100, 60),
                        new ResonantiaProperties.RunsProperties(16_384)
                ),
                tokenService
        );
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get("resonantia:chart:" + SHA)).thenReturn(null);
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.of(new TrackEntity(
                SHA, "Local Song", "User", "local.mp3", "audio/mpeg", 1000L, 120.0, 22050,
                "aa/" + SHA + ".mp3", NOW, ModerationStatus.PENDING_REVIEW, TrackSourceType.COMMUNITY_UPLOAD, null, null, null
        )));
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.of(CHART_JSON));

        assertThatThrownBy(() -> moderatedService.getChart(SHA, null, false))
                .isInstanceOf(ResourceNotFoundException.class);

        String token = tokenService.issueToken(SHA);
        BeatmapQueryService.ChartLookupResult localRes = moderatedService.getChart(SHA, token, false);
        assertThat(localRes.chartJson()).isEqualTo(CHART_JSON);
        assertThat(localRes.cacheStatus()).isEqualTo(BeatmapQueryService.CACHE_BYPASS);
    }
}
