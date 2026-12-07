package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.RedisKeys;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.exception.QueuePublishException;
import com.odonegatti.resonantia.validation.Sha256Validator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.dao.DataAccessException;
import org.springframework.data.redis.connection.stream.RecordId;
import org.springframework.data.redis.connection.stream.StreamRecords;
import org.springframework.data.redis.connection.stream.StringRecord;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

@Service
public class RedisStreamPublisher {

    private static final Logger log = LoggerFactory.getLogger(RedisStreamPublisher.class);

    private final StringRedisTemplate redisTemplate;
    private final ResonantiaProperties properties;
    private final Clock clock;

    @Autowired
    public RedisStreamPublisher(StringRedisTemplate redisTemplate, ResonantiaProperties properties) {
        this(redisTemplate, properties, Clock.systemUTC());
    }

    RedisStreamPublisher(StringRedisTemplate redisTemplate, ResonantiaProperties properties, Clock clock) {
        this.redisTemplate = redisTemplate;
        this.properties = properties;
        this.clock = clock;
    }

    public boolean hasCachedChart(String sha256) {
        try {
            return Boolean.TRUE.equals(redisTemplate.hasKey(RedisKeys.chartCacheKey(sha256)));
        } catch (DataAccessException ex) {
            log.warn("Redis unavailable during chart cache check for {}: {}", sha256, ex.getMessage());
            return false;
        }
    }

    public void cacheChartJson(String sha256, String chartJson) {
        try {
            Duration ttl = Duration.ofSeconds(properties.redis().chartCacheTtlSeconds());
            redisTemplate.opsForValue().set(RedisKeys.chartCacheKey(sha256), chartJson, ttl);
        } catch (DataAccessException ex) {
            log.warn("Failed to warm Redis chart cache for {}: {}", sha256, ex.getMessage());
        }
    }

    public String publishTrackAnalysisJob(
            UUID jobId,
            String sha256,
            String audioPath,
            String title,
            String artist
    ) {
        return publishTrackAnalysisJob(jobId, sha256, audioPath, title, artist, true);
    }

    public String publishTrackAnalysisJob(
            UUID jobId,
            String sha256,
            String audioPath,
            String title,
            String artist,
            boolean cacheChartInPublicRedis
    ) {
        try {
            writeInitialQueuedSnapshot(jobId, sha256);

            Map<String, String> payload = new LinkedHashMap<>();
            payload.put("job_id", jobId.toString());
            payload.put("sha256", sha256);
            payload.put("audio_path", audioPath);
            payload.put("title", title);
            payload.put("artist", artist);
            payload.put("cache_chart", cacheChartInPublicRedis ? "true" : "false");

            StringRecord record = StreamRecords.string(payload)
                    .withStreamKey(properties.redis().streamKey());
            RecordId recordId = redisTemplate.opsForStream().add(record);
            if (recordId == null) {
                throw new QueuePublishException("Redis XADD returned null RecordId for job " + jobId, null);
            }
            return recordId.getValue();
        } catch (QueuePublishException ex) {
            throw ex;
        } catch (DataAccessException ex) {
            throw new QueuePublishException("Redis unavailable while publishing job " + jobId, ex);
        }
    }

    public Optional<String> resolveCdrAlias(String rawSha256) {
        if (rawSha256 == null || rawSha256.isBlank()) {
            return Optional.empty();
        }
        try {
            String mapped = redisTemplate.opsForValue().get(RedisKeys.cdrAliasKey(rawSha256));
            if (mapped == null || mapped.isBlank()) {
                return Optional.empty();
            }
            return Optional.of(Sha256Validator.normalizeAndValidate(mapped));
        } catch (IllegalArgumentException ex) {
            return Optional.empty();
        } catch (DataAccessException ex) {
            log.warn("Redis unavailable during CDR alias lookup for {}: {}", rawSha256, ex.getMessage());
            return Optional.empty();
        }
    }

    public void recordCdrAlias(String rawSha256, String cleanSha256) {
        if (rawSha256 == null || cleanSha256 == null || rawSha256.equalsIgnoreCase(cleanSha256)) {
            return;
        }
        try {
            Duration ttl = Duration.ofSeconds(properties.redis().chartCacheTtlSeconds());
            redisTemplate.opsForValue().set(
                    RedisKeys.cdrAliasKey(rawSha256),
                    Sha256Validator.normalizeAndValidate(cleanSha256),
                    ttl
            );
        } catch (DataAccessException ex) {
            log.warn("Failed to record CDR alias {} -> {}: {}", rawSha256, cleanSha256, ex.getMessage());
        }
    }

    public void evictTrackCaches(String sha256) {
        try {
            redisTemplate.delete(java.util.List.of(
                    RedisKeys.chartCacheKey(sha256),
                    RedisKeys.pendingChartKey(sha256),
                    RedisKeys.leaderboardZsetKey(sha256),
                    RedisKeys.leaderboardMetaKey(sha256),
                    RedisKeys.leaderboardWarmedKey(sha256)
            ));
        } catch (DataAccessException ex) {
            log.warn("Failed to evict Redis caches for {}: {}", sha256, ex.getMessage());
        }
    }

    private void writeInitialQueuedSnapshot(UUID jobId, String sha256) {
        String key = RedisKeys.jobSnapshotKey(jobId);
        Map<String, String> snapshot = new LinkedHashMap<>();
        snapshot.put("job_id", jobId.toString());
        snapshot.put("sha256", sha256);
        snapshot.put("status", "QUEUED");
        snapshot.put("worker_id", "");
        snapshot.put("attempt", "0");
        snapshot.put("processing_ms", "");
        snapshot.put("error_code", "");
        snapshot.put("updated_at", Instant.now(clock).truncatedTo(ChronoUnit.SECONDS).toString());

        redisTemplate.opsForHash().putAll(key, snapshot);
        redisTemplate.expire(key, Duration.ofSeconds(properties.redis().jobSnapshotTtlSeconds()));
    }
}
