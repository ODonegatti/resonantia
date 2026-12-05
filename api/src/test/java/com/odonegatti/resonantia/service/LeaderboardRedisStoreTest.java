package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.LeaderboardPageResponse;
import com.odonegatti.resonantia.model.PlayerBestRun;
import com.odonegatti.resonantia.model.RunEntity;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InOrder;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.core.DefaultTypedTuple;
import org.springframework.data.redis.core.HashOperations;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.data.redis.core.ZSetOperations;
import org.springframework.data.redis.core.script.RedisScript;

import java.math.BigDecimal;
import java.time.Duration;
import java.time.Instant;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.ArgumentMatchers.anySet;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class LeaderboardRedisStoreTest {

    private static final String SHA = "a".repeat(64);
    private static final Instant NOW = Instant.parse("2026-12-05T22:00:00Z");

    @Mock
    private StringRedisTemplate redisTemplate;
    @Mock
    private ZSetOperations<String, String> zSetOps;
    @Mock
    private HashOperations<String, Object, Object> hashOps;
    @Mock
    private ValueOperations<String, String> valueOps;

    private ObjectMapper objectMapper;
    private LeaderboardRedisStore store;

    @BeforeEach
    void setUp() {
        objectMapper = new ObjectMapper().findAndRegisterModules();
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
        store = new LeaderboardRedisStore(redisTemplate, objectMapper, props);
    }

    @Test
    void shouldInterpretWarmAndColdLuaResponsesAccurately() {
        RunEntity run = new RunEntity(
                UUID.randomUUID(), SHA, "ODonegatti", 95_000, new BigDecimal("98.50"),
                120, 100, 10, 1, null, NOW
        );

        when(redisTemplate.execute(any(RedisScript.class), anyList(), any(), any(), any(), any()))
                .thenReturn(List.of(1L, 1L, 95_000L, 0L));

        LeaderboardRedisStore.AtomicUpdateResult warm = store.updateIfWarm(SHA, run);
        assertThat(warm.warm()).isTrue();
        assertThat(warm.personalBest()).isTrue();
        assertThat(warm.bestScore()).isEqualTo(95_000);
        assertThat(warm.rank()).isEqualTo(1L);

        when(redisTemplate.execute(any(RedisScript.class), anyList(), any(), any(), any(), any()))
                .thenReturn(List.of(0L, 0L, 0L, -1L));

        LeaderboardRedisStore.AtomicUpdateResult cold = store.updateIfWarm(SHA, run);
        assertThat(cold.warm()).isFalse();
        assertThat(cold.redisUnavailable()).isFalse();
    }

    @Test
    void shouldSetWarmedSentinelLastWhenWarmingLeaderboard() {
        when(redisTemplate.opsForZSet()).thenReturn(zSetOps);
        when(redisTemplate.opsForHash()).thenReturn(hashOps);
        when(redisTemplate.opsForValue()).thenReturn(valueOps);

        PlayerBestRun p1 = new PlayerBestRun(UUID.randomUUID(), SHA, "Knight", 88_000, new BigDecimal("95.00"), 80, NOW);
        store.warmLeaderboard(SHA, List.of(p1));

        InOrder order = inOrder(redisTemplate, zSetOps, hashOps, valueOps);
        order.verify(zSetOps).add(eq("resonantia:leaderboard:" + SHA), anySet());
        order.verify(hashOps).putAll(eq("resonantia:leaderboard:" + SHA + ":meta"), anyMap());
        order.verify(valueOps).set("resonantia:leaderboard:" + SHA + ":warmed", "1", Duration.ofSeconds(3_600));
    }

    @Test
    void shouldUseShortEmptySentinelTtlWhenTrackHasNoRuns() {
        when(redisTemplate.opsForValue()).thenReturn(valueOps);

        store.warmLeaderboard(SHA, List.of());

        verify(valueOps).set("resonantia:leaderboard:" + SHA + ":warmed", "1", Duration.ofSeconds(60));
    }

    @Test
    void shouldReadRankedPageFromWarmZsetAndMetaHash() throws Exception {
        UUID runId = UUID.randomUUID();
        when(redisTemplate.hasKey("resonantia:leaderboard:" + SHA + ":warmed")).thenReturn(true);
        when(redisTemplate.opsForZSet()).thenReturn(zSetOps);
        when(redisTemplate.opsForHash()).thenReturn(hashOps);
        when(zSetOps.zCard("resonantia:leaderboard:" + SHA)).thenReturn(3L);

        Set<ZSetOperations.TypedTuple<String>> tuples = new LinkedHashSet<>();
        tuples.add(new DefaultTypedTuple<>("Ace", 99_000.0));
        tuples.add(new DefaultTypedTuple<>("Beta", 85_000.0));
        when(zSetOps.reverseRangeWithScores("resonantia:leaderboard:" + SHA, 0, 1)).thenReturn(tuples);

        String metaAce = objectMapper.writeValueAsString(
                new LeaderboardRedisStore.CachedPlayerMeta(runId, new BigDecimal("99.10"), 200, NOW)
        );
        when(hashOps.multiGet("resonantia:leaderboard:" + SHA + ":meta", List.of("Ace", "Beta")))
                .thenReturn(List.of(metaAce, ""));

        Optional<LeaderboardPageResponse> page = store.readPageIfWarm(SHA, 0, 2);

        assertThat(page).isPresent();
        assertThat(page.get().totalPlayers()).isEqualTo(3L);
        assertThat(page.get().totalPages()).isEqualTo(2);
        assertThat(page.get().entries()).hasSize(2);
        assertThat(page.get().entries().get(0).rank()).isEqualTo(1L);
        assertThat(page.get().entries().get(0).playerTag()).isEqualTo("Ace");
        assertThat(page.get().entries().get(0).accuracy()).isEqualByComparingTo("99.10");
        assertThat(page.get().entries().get(1).rank()).isEqualTo(2L);
    }
}
