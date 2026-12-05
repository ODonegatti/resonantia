package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.RedisKeys;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.TrackMetadataResponse;
import com.odonegatti.resonantia.exception.AnalysisConflictException;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.Sha256Validator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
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

    public BeatmapQueryService(
            StringRedisTemplate redisTemplate,
            BeatmapRepository beatmapRepository,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            ResonantiaProperties properties
    ) {
        this.redisTemplate = redisTemplate;
        this.beatmapRepository = beatmapRepository;
        this.trackRepository = trackRepository;
        this.analysisJobRepository = analysisJobRepository;
        this.properties = properties;
    }

    public record ChartLookupResult(String chartJson, String cacheStatus) {
    }

    public ChartLookupResult getChart(String rawSha256) {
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

        Optional<String> chartFromDb = beatmapRepository.findChartJsonByTrackSha256(sha256);
        if (chartFromDb.isPresent()) {
            String chartJson = chartFromDb.get();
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
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        TrackEntity track = trackRepository.findBySha256(sha256)
                .orElseThrow(() -> new ResourceNotFoundException("Track", sha256));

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
}
