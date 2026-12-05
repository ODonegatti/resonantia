package com.odonegatti.resonantia.ratelimit;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.script.RedisScript;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class RedisRateLimiterTest {

    private static final Instant FIXED_NOW = Instant.ofEpochSecond(1_796_500_020L);
    private static final Clock FIXED_CLOCK = Clock.fixed(FIXED_NOW, ZoneOffset.UTC);

    @Mock
    private StringRedisTemplate redisTemplate;

    @Test
    void shouldAllowRequestsWithinWindowLimitAndDenyWhenExceeded() {
        RedisRateLimiter limiter = new RedisRateLimiter(redisTemplate, props(true, 5, 30), FIXED_CLOCK);
        long bucket = FIXED_NOW.getEpochSecond() / 60L;
        String expectedKey = "resonantia:ratelimit:uploads:203.0.113.10:" + bucket;

        when(redisTemplate.execute(any(RedisScript.class), eq(List.of(expectedKey)), eq("60")))
                .thenReturn(List.of(5L, 40L), List.of(6L, 38L));

        RedisRateLimiter.RateLimitDecision fifth = limiter.check(RateLimitScope.UPLOAD, "203.0.113.10");
        assertThat(fifth.allowed()).isTrue();
        assertThat(fifth.limit()).isEqualTo(5);
        assertThat(fifth.remaining()).isEqualTo(0);
        assertThat(fifth.resetEpochSeconds()).isEqualTo(FIXED_NOW.getEpochSecond() + 40L);

        RedisRateLimiter.RateLimitDecision sixth = limiter.check(RateLimitScope.UPLOAD, "203.0.113.10");
        assertThat(sixth.allowed()).isFalse();
        assertThat(sixth.remaining()).isEqualTo(0);
        assertThat(sixth.retryAfterSeconds()).isEqualTo(38L);
    }

    @Test
    void shouldBypassWhenDisabledAndFailOpenWhenRedisUnavailable() {
        RedisRateLimiter disabled = new RedisRateLimiter(redisTemplate, props(false, 5, 30), FIXED_CLOCK);
        RedisRateLimiter.RateLimitDecision bypassed = disabled.check(RateLimitScope.RUN, "127.0.0.1");
        assertThat(bypassed.allowed()).isTrue();
        assertThat(bypassed.remaining()).isEqualTo(30);
        verifyNoInteractions(redisTemplate);

        RedisRateLimiter enabled = new RedisRateLimiter(redisTemplate, props(true, 5, 30), FIXED_CLOCK);
        when(redisTemplate.execute(any(RedisScript.class), any(), any()))
                .thenThrow(new RedisConnectionFailureException("Redis down"));

        RedisRateLimiter.RateLimitDecision failOpen = enabled.check(RateLimitScope.UPLOAD, "127.0.0.1");
        assertThat(failOpen.allowed()).isTrue();
        assertThat(failOpen.limit()).isEqualTo(5);
    }

    private static ResonantiaProperties props(boolean enabled, int uploads, int runs) {
        return new ResonantiaProperties(
                new ResonantiaProperties.HealthProperties(2),
                new ResonantiaProperties.StorageProperties("/data/uploads", 20),
                new ResonantiaProperties.RedisProperties(
                        "resonantia:tracks:stream", "audio-workers", "resonantia:tracks:dlq",
                        86_400, 86_400, 3_600
                ),
                new ResonantiaProperties.SseProperties(300_000, 15_000),
                new ResonantiaProperties.RateLimitProperties(enabled, uploads, runs, 60, true),
                new ResonantiaProperties.LeaderboardProperties(20, 100, 60),
                new ResonantiaProperties.RunsProperties(16_384)
        );
    }
}
