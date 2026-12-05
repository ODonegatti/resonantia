package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.RedisKeys;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.LeaderboardEntryDto;
import com.odonegatti.resonantia.dto.LeaderboardPageResponse;
import com.odonegatti.resonantia.model.PlayerBestRun;
import com.odonegatti.resonantia.model.RunEntity;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.data.redis.core.DefaultTypedTuple;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ZSetOperations;
import org.springframework.data.redis.core.script.DefaultRedisScript;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;

@Service
public class LeaderboardRedisStore {

    private static final Logger log = LoggerFactory.getLogger(LeaderboardRedisStore.class);

    private static final String UPDATE_IF_WARM_LUA = """
            if redis.call('EXISTS', KEYS[3]) == 0 then
                return {0, 0, 0, -1}
            end
            local existing = redis.call('ZSCORE', KEYS[1], ARGV[1])
            local newScore = tonumber(ARGV[2])
            local personalBest = 0
            local bestScore = newScore
            if (not existing) or (newScore > tonumber(existing)) then
                redis.call('ZADD', KEYS[1], newScore, ARGV[1])
                redis.call('HSET', KEYS[2], ARGV[1], ARGV[3])
                personalBest = 1
                bestScore = newScore
            else
                bestScore = tonumber(existing)
            end
            local ttl = tonumber(ARGV[4])
            redis.call('EXPIRE', KEYS[1], ttl)
            redis.call('EXPIRE', KEYS[2], ttl)
            redis.call('EXPIRE', KEYS[3], ttl)
            local rank = redis.call('ZREVRANK', KEYS[1], ARGV[1])
            if not rank then
                rank = -1
            end
            return {1, personalBest, bestScore, rank}
            """;

    private final DefaultRedisScript<List> updateIfWarmScript;
    private final StringRedisTemplate redisTemplate;
    private final ObjectMapper objectMapper;
    private final ResonantiaProperties properties;

    public LeaderboardRedisStore(
            StringRedisTemplate redisTemplate,
            ObjectMapper objectMapper,
            ResonantiaProperties properties
    ) {
        this.redisTemplate = redisTemplate;
        this.objectMapper = objectMapper;
        this.properties = properties;
        this.updateIfWarmScript = new DefaultRedisScript<>();
        this.updateIfWarmScript.setScriptText(UPDATE_IF_WARM_LUA);
        this.updateIfWarmScript.setResultType(List.class);
    }

    public record AtomicUpdateResult(
            boolean warm,
            boolean redisUnavailable,
            boolean personalBest,
            int bestScore,
            long rank
    ) {
        static AtomicUpdateResult coldCache() {
            return new AtomicUpdateResult(false, false, false, 0, -1);
        }

        static AtomicUpdateResult unavailable() {
            return new AtomicUpdateResult(false, true, false, 0, -1);
        }
    }

    record CachedPlayerMeta(
            UUID runId,
            BigDecimal accuracy,
            int maxCombo,
            Instant achievedAt
    ) {
    }

    public AtomicUpdateResult updateIfWarm(String sha256, RunEntity run) {
        String zsetKey = RedisKeys.leaderboardZsetKey(sha256);
        String metaKey = RedisKeys.leaderboardMetaKey(sha256);
        String warmedKey = RedisKeys.leaderboardWarmedKey(sha256);
        String metaJson = serializeMeta(new CachedPlayerMeta(
                run.id(), run.accuracy(), run.maxCombo(), run.createdAt()
        ));
        String ttlStr = String.valueOf(properties.redis().leaderboardCacheTtlSeconds());

        try {
            List<?> rawResult = redisTemplate.execute(
                    updateIfWarmScript,
                    List.of(zsetKey, metaKey, warmedKey),
                    run.playerTag(),
                    String.valueOf(run.score()),
                    metaJson,
                    ttlStr
            );
            if (rawResult == null || rawResult.size() < 4) {
                return AtomicUpdateResult.coldCache();
            }
            long wasWarm = toLong(rawResult.get(0));
            if (wasWarm == 0L) {
                return AtomicUpdateResult.coldCache();
            }
            boolean personalBest = toLong(rawResult.get(1)) == 1L;
            int bestScore = (int) toLong(rawResult.get(2));
            long zeroBasedRank = toLong(rawResult.get(3));
            long rank = zeroBasedRank >= 0 ? zeroBasedRank + 1L : 1L;
            return new AtomicUpdateResult(true, false, personalBest, bestScore, rank);
        } catch (DataAccessException ex) {
            log.warn("Redis unavailable during atomic leaderboard update for {}: {}", sha256, ex.getMessage());
            return AtomicUpdateResult.unavailable();
        }
    }

    public void warmLeaderboard(String sha256, List<PlayerBestRun> allBestRuns) {
        String zsetKey = RedisKeys.leaderboardZsetKey(sha256);
        String metaKey = RedisKeys.leaderboardMetaKey(sha256);
        String warmedKey = RedisKeys.leaderboardWarmedKey(sha256);

        try {
            redisTemplate.delete(List.of(zsetKey, metaKey));
            if (allBestRuns.isEmpty()) {
                Duration emptyTtl = Duration.ofSeconds(properties.leaderboard().emptySentinelTtlSeconds());
                redisTemplate.opsForValue().set(warmedKey, "1", emptyTtl);
                return;
            }

            Set<ZSetOperations.TypedTuple<String>> tuples = new HashSet<>(allBestRuns.size());
            Map<String, String> metaMap = new HashMap<>(allBestRuns.size());
            for (PlayerBestRun run : allBestRuns) {
                tuples.add(new DefaultTypedTuple<>(run.playerTag(), (double) run.score()));
                metaMap.put(run.playerTag(), serializeMeta(new CachedPlayerMeta(
                        run.runId(), run.accuracy(), run.maxCombo(), run.achievedAt()
                )));
            }

            Duration ttl = Duration.ofSeconds(properties.redis().leaderboardCacheTtlSeconds());
            redisTemplate.opsForZSet().add(zsetKey, tuples);
            redisTemplate.opsForHash().putAll(metaKey, metaMap);
            redisTemplate.expire(zsetKey, ttl);
            redisTemplate.expire(metaKey, ttl);
            // Sentinela :warmed gravado por último para que leitores concorrentes nunca vejam ZSET parcial
            redisTemplate.opsForValue().set(warmedKey, "1", ttl);
        } catch (DataAccessException ex) {
            log.warn("Failed to warm Redis leaderboard cache for {}: {}", sha256, ex.getMessage());
        }
    }

    public Optional<LeaderboardPageResponse> readPageIfWarm(String sha256, int page, int size) {
        String zsetKey = RedisKeys.leaderboardZsetKey(sha256);
        String metaKey = RedisKeys.leaderboardMetaKey(sha256);
        String warmedKey = RedisKeys.leaderboardWarmedKey(sha256);

        if (!Boolean.TRUE.equals(redisTemplate.hasKey(warmedKey))) {
            return Optional.empty();
        }

        Long totalBoxed = redisTemplate.opsForZSet().zCard(zsetKey);
        long totalPlayers = totalBoxed != null ? totalBoxed : 0L;
        int totalPages = totalPlayers == 0 ? 0 : (int) Math.ceil((double) totalPlayers / size);

        long start = (long) page * size;
        if (totalPlayers == 0 || start >= totalPlayers) {
            return Optional.of(new LeaderboardPageResponse(sha256, page, size, totalPlayers, totalPages, List.of()));
        }

        long end = start + size - 1L;
        Set<ZSetOperations.TypedTuple<String>> range = redisTemplate.opsForZSet()
                .reverseRangeWithScores(zsetKey, start, end);
        if (range == null || range.isEmpty()) {
            return Optional.of(new LeaderboardPageResponse(sha256, page, size, totalPlayers, totalPages, List.of()));
        }

        List<ZSetOperations.TypedTuple<String>> orderedTuples = new ArrayList<>(range);
        List<Object> playerKeys = orderedTuples.stream()
                .map(t -> (Object) t.getValue())
                .toList();
        List<Object> rawMetaList = redisTemplate.opsForHash().multiGet(metaKey, playerKeys);

        List<LeaderboardEntryDto> entries = new ArrayList<>(orderedTuples.size());
        for (int i = 0; i < orderedTuples.size(); i++) {
            ZSetOperations.TypedTuple<String> tuple = orderedTuples.get(i);
            String playerTag = tuple.getValue();
            int score = tuple.getScore() != null ? tuple.getScore().intValue() : 0;
            Object rawMeta = (rawMetaList != null && i < rawMetaList.size()) ? rawMetaList.get(i) : null;
            CachedPlayerMeta meta = deserializeMeta(rawMeta != null ? rawMeta.toString() : null);

            entries.add(new LeaderboardEntryDto(
                    start + i + 1L,
                    playerTag,
                    score,
                    meta != null ? meta.accuracy() : BigDecimal.ZERO,
                    meta != null ? meta.maxCombo() : 0,
                    meta != null ? meta.runId() : null,
                    meta != null ? meta.achievedAt() : null
            ));
        }

        return Optional.of(new LeaderboardPageResponse(sha256, page, size, totalPlayers, totalPages, entries));
    }

    private String serializeMeta(CachedPlayerMeta meta) {
        try {
            return objectMapper.writeValueAsString(meta);
        } catch (JsonProcessingException ex) {
            throw new IllegalStateException("Failed to serialize leaderboard player metadata", ex);
        }
    }

    private CachedPlayerMeta deserializeMeta(String rawJson) {
        if (rawJson == null || rawJson.isBlank()) {
            return null;
        }
        try {
            return objectMapper.readValue(rawJson, CachedPlayerMeta.class);
        } catch (JsonProcessingException ex) {
            log.warn("Failed to deserialize cached leaderboard meta JSON: {}", ex.getMessage());
            return null;
        }
    }

    private static long toLong(Object val) {
        if (val instanceof Number number) {
            return number.longValue();
        }
        return Long.parseLong(String.valueOf(val));
    }
}
