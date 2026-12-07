package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.RedisKeys;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.TrackMetadataResponse;
import com.odonegatti.resonantia.exception.AnalysisConflictException;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.Sha256Validator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.dao.DataAccessException;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.util.Optional;

@Service
public class BeatmapQueryService {

    public static final String CACHE_HIT = "HIT";
    public static final String CACHE_MISS = "MISS";
    public static final String CACHE_BYPASS = "BYPASS";

    private static final Logger log = LoggerFactory.getLogger(BeatmapQueryService.class);

    private final StringRedisTemplate redisTemplate;
    private final BeatmapRepository beatmapRepository;
    private final TrackRepository trackRepository;
    private final AnalysisJobRepository analysisJobRepository;
    private final ResonantiaProperties properties;
    private final ChartAccessTokenService chartAccessTokenService;

    @Autowired
    public BeatmapQueryService(
            StringRedisTemplate redisTemplate,
            BeatmapRepository beatmapRepository,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            ResonantiaProperties properties,
            ObjectProvider<ChartAccessTokenService> chartAccessTokenServiceProvider
    ) {
        this(
                redisTemplate,
                beatmapRepository,
                trackRepository,
                analysisJobRepository,
                properties,
                chartAccessTokenServiceProvider != null ? chartAccessTokenServiceProvider.getIfAvailable() : null
        );
    }

    public BeatmapQueryService(
            StringRedisTemplate redisTemplate,
            BeatmapRepository beatmapRepository,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            ResonantiaProperties properties
    ) {
        this(redisTemplate, beatmapRepository, trackRepository, analysisJobRepository, properties, (ChartAccessTokenService) null);
    }

    BeatmapQueryService(
            StringRedisTemplate redisTemplate,
            BeatmapRepository beatmapRepository,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            ResonantiaProperties properties,
            ChartAccessTokenService chartAccessTokenService
    ) {
        this.redisTemplate = redisTemplate;
        this.beatmapRepository = beatmapRepository;
        this.trackRepository = trackRepository;
        this.analysisJobRepository = analysisJobRepository;
        this.properties = properties;
        this.chartAccessTokenService = chartAccessTokenService;
    }

    public record ChartLookupResult(String chartJson, String cacheStatus) {
    }

    public ChartLookupResult getChart(String rawSha256) {
        return getChart(rawSha256, null, false);
    }

    public ChartLookupResult getChart(String rawSha256, String accessToken, boolean isAdmin) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        boolean redisUnavailable = false;

        try {
            String cached = redisTemplate.opsForValue().get(RedisKeys.chartCacheKey(sha256));
            if (cached != null && !cached.isBlank()) {
                return new ChartLookupResult(cached, CACHE_HIT);
            }
        } catch (DataAccessException ex) {
            redisUnavailable = true;
            log.warn("Redis unavailable during chart lookup for {}; falling back to PostgreSQL: {}", sha256, ex.getMessage());
        }

        Optional<TrackEntity> trackOpt = trackRepository.findBySha256(sha256);
        boolean isApproved = true;
        if (trackOpt.isPresent()) {
            ModerationStatus status = trackOpt.get().moderationStatus() != null
                    ? trackOpt.get().moderationStatus()
                    : ModerationStatus.APPROVED;
            if (status == ModerationStatus.REJECTED) {
                throw new ResourceNotFoundException("Beatmap", sha256);
            }
            isApproved = status == ModerationStatus.APPROVED;
            if (!isApproved && !isAdmin && !isTokenAuthorized(sha256, accessToken)) {
                throw new ResourceNotFoundException("Beatmap", sha256);
            }
        }

        Optional<String> chartFromDb = beatmapRepository.findChartJsonByTrackSha256(sha256);
        if (chartFromDb.isPresent()) {
            String chartJson = chartFromDb.get();
            if (!isApproved) {
                return new ChartLookupResult(chartJson, CACHE_BYPASS);
            }
            if (!redisUnavailable) {
                try {
                    redisTemplate.opsForValue().set(
                            RedisKeys.chartCacheKey(sha256),
                            chartJson,
                            Duration.ofSeconds(properties.redis().chartCacheTtlSeconds())
                    );
                } catch (DataAccessException ex) {
                    redisUnavailable = true;
                    log.warn("Failed to populate Redis chart cache for {}: {}", sha256, ex.getMessage());
                }
            }
            return new ChartLookupResult(chartJson, redisUnavailable ? CACHE_BYPASS : CACHE_MISS);
        }

        Optional<AnalysisJobEntity> activeJob = analysisJobRepository.findActiveByTrackSha256(sha256);
        if (activeJob.isPresent()) {
            AnalysisJobEntity job = activeJob.get();
            throw new AnalysisConflictException(
                    "Beatmap for track " + sha256 + " is currently " + job.status().name(),
                    job.id(),
                    sha256,
                    job.status(),
                    TrackIngestionService.streamUrl(job.id())
            );
        }

        throw new ResourceNotFoundException("Beatmap", sha256);
    }

    public TrackMetadataResponse getTrackMetadata(String rawSha256) {
        return getTrackMetadata(rawSha256, false);
    }

    public TrackMetadataResponse getTrackMetadata(String rawSha256, boolean isAdmin) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        TrackEntity track = trackRepository.findBySha256(sha256)
                .orElseThrow(() -> new ResourceNotFoundException("Track", sha256));

        ModerationStatus status = track.moderationStatus() != null
                ? track.moderationStatus()
                : ModerationStatus.APPROVED;
        if (status != ModerationStatus.APPROVED && !isAdmin) {
            throw new ResourceNotFoundException("Track", sha256);
        }

        boolean hasChart = beatmapRepository.existsByTrackSha256(sha256);
        Optional<AnalysisJobEntity> latestJob = analysisJobRepository.findLatestByTrackSha256(sha256);

        return new TrackMetadataResponse(
                track.sha256(),
                track.title(),
                track.artist(),
                track.originalFilename(),
                track.contentType(),
                track.sizeBytes(),
                track.durationSec(),
                track.sampleRateHz(),
                hasChart,
                TrackIngestionService.chartUrl(sha256),
                latestJob.map(AnalysisJobEntity::id).orElse(null),
                latestJob.map(AnalysisJobEntity::status).orElse(null),
                latestJob.filter(j -> j.status().isActive())
                        .map(j -> TrackIngestionService.streamUrl(j.id()))
                        .orElse(null),
                track.createdAt()
        );
    }

    private boolean isTokenAuthorized(String sha256, String accessToken) {
        return chartAccessTokenService != null && chartAccessTokenService.isValid(sha256, accessToken);
    }
}
