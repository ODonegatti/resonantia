package com.odonegatti.resonantia.ratelimit;

import com.odonegatti.resonantia.config.AdminAuthProperties;
import com.odonegatti.resonantia.config.RedisKeys;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.dao.DataAccessException;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.script.DefaultRedisScript;
import org.springframework.stereotype.Service;

import java.time.Clock;
import java.util.List;

@Service
public class RedisRateLimiter {

    private static final Logger log = LoggerFactory.getLogger(RedisRateLimiter.class);
    private static final int DEFAULT_ADMIN_LOGIN_LIMIT = 5;

    private static final String FIXED_WINDOW_LUA = """
            local current = redis.call('INCR', KEYS[1])
            if current == 1 then
                redis.call('EXPIRE', KEYS[1], tonumber(ARGV[1]))
            end
            local ttl = redis.call('TTL', KEYS[1])
            if ttl < 0 then
                ttl = tonumber(ARGV[1])
            end
            return {current, ttl}
            """;

    private final DefaultRedisScript<List> fixedWindowScript;
    private final StringRedisTemplate redisTemplate;
    private final ResonantiaProperties properties;
    private final int adminLoginAttemptsPerMinute;
    private final Clock clock;

    @Autowired
    public RedisRateLimiter(
            StringRedisTemplate redisTemplate,
            ResonantiaProperties properties,
            ObjectProvider<AdminAuthProperties> adminAuthPropertiesProvider
    ) {
        this(
                redisTemplate,
                properties,
                adminAuthPropertiesProvider != null && adminAuthPropertiesProvider.getIfAvailable() != null
                        ? adminAuthPropertiesProvider.getIfAvailable().loginAttemptsPerMinute()
                        : DEFAULT_ADMIN_LOGIN_LIMIT,
                Clock.systemUTC()
        );
    }

    RedisRateLimiter(StringRedisTemplate redisTemplate, ResonantiaProperties properties, Clock clock) {
        this(redisTemplate, properties, DEFAULT_ADMIN_LOGIN_LIMIT, clock);
    }

    RedisRateLimiter(
            StringRedisTemplate redisTemplate,
            ResonantiaProperties properties,
            int adminLoginAttemptsPerMinute,
            Clock clock
    ) {
        this.redisTemplate = redisTemplate;
        this.properties = properties;
        this.adminLoginAttemptsPerMinute = Math.max(1, adminLoginAttemptsPerMinute);
        this.clock = clock;
        this.fixedWindowScript = new DefaultRedisScript<>();
        this.fixedWindowScript.setScriptText(FIXED_WINDOW_LUA);
        this.fixedWindowScript.setResultType(List.class);
    }

    public record RateLimitDecision(
            boolean allowed,
            int limit,
            int remaining,
            long retryAfterSeconds,
            long resetEpochSeconds
    ) {
    }

    public RateLimitDecision check(RateLimitScope scope, String clientIp) {
        int limit = resolveLimit(scope);
        int windowSeconds = properties.rateLimit().windowSeconds();
        long nowEpoch = clock.instant().getEpochSecond();

        if (!properties.rateLimit().enabled()) {
            return new RateLimitDecision(true, limit, limit, 0L, nowEpoch + windowSeconds);
        }

        long bucket = nowEpoch / windowSeconds;
        String key = RedisKeys.rateLimitKey(scope.keySegment(), clientIp, bucket);

        try {
            List<?> result = redisTemplate.execute(
                    fixedWindowScript,
                    List.of(key),
                    String.valueOf(windowSeconds)
            );
            if (result == null || result.size() < 2) {
                return new RateLimitDecision(true, limit, limit, 0L, nowEpoch + windowSeconds);
            }
            long current = toLong(result.get(0));
            long ttl = Math.max(1L, toLong(result.get(1)));
            long resetEpoch = nowEpoch + ttl;

            if (current <= limit) {
                int remaining = (int) Math.max(0L, limit - current);
                return new RateLimitDecision(true, limit, remaining, 0L, resetEpoch);
            }
            return new RateLimitDecision(false, limit, 0, ttl, resetEpoch);
        } catch (DataAccessException ex) {
            log.warn("Redis unavailable during rate limit check ({} / {}); failing open: {}",
                    scope.keySegment(), clientIp, ex.getMessage());
            return new RateLimitDecision(true, limit, limit, 0L, nowEpoch + windowSeconds);
        }
    }

    private int resolveLimit(RateLimitScope scope) {
        return switch (scope) {
            case UPLOAD -> properties.rateLimit().uploadsPerMinute();
            case RUN -> properties.rateLimit().runsPerMinute();
            case ADMIN_LOGIN -> adminLoginAttemptsPerMinute;
        };
    }

    private static long toLong(Object val) {
        if (val instanceof Number number) {
            return number.longValue();
        }
        return Long.parseLong(String.valueOf(val));
    }
}
