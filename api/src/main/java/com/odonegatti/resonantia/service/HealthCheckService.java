package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.dto.DependencyHealth;
import com.odonegatti.resonantia.dto.HealthStatusResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.redis.connection.RedisConnection;
import org.springframework.data.redis.connection.RedisConnectionFactory;
import org.springframework.stereotype.Service;

import javax.sql.DataSource;
import java.sql.Connection;
import java.time.Clock;
import java.time.Instant;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;

@Service
public class HealthCheckService {

    private static final Logger log = LoggerFactory.getLogger(HealthCheckService.class);

    private final DataSource dataSource;
    private final RedisConnectionFactory redisConnectionFactory;
    private final String serviceName;
    private final int dbValidationTimeoutSeconds;
    private final Clock clock;

    @Autowired
    public HealthCheckService(
            DataSource dataSource,
            RedisConnectionFactory redisConnectionFactory,
            @Value("${spring.application.name:resonantia-api}") String serviceName,
            @Value("${resonantia.health.db-validation-timeout-seconds:2}") int dbValidationTimeoutSeconds
    ) {
        this(dataSource, redisConnectionFactory, serviceName, dbValidationTimeoutSeconds, Clock.systemUTC());
    }

    HealthCheckService(
            DataSource dataSource,
            RedisConnectionFactory redisConnectionFactory,
            String serviceName,
            int dbValidationTimeoutSeconds,
            Clock clock
    ) {
        this.dataSource = dataSource;
        this.redisConnectionFactory = redisConnectionFactory;
        this.serviceName = serviceName;
        this.dbValidationTimeoutSeconds = dbValidationTimeoutSeconds;
        this.clock = clock;
    }

    public HealthStatusResponse checkHealth() {
        DependencyHealth postgres = checkPostgres();
        DependencyHealth redis = checkRedis();

        Map<String, DependencyHealth> dependencies = new LinkedHashMap<>();
        dependencies.put("postgres", postgres);
        dependencies.put("redis", redis);

        String overallStatus = (postgres.isUp() && redis.isUp())
                ? DependencyHealth.UP
                : DependencyHealth.DOWN;

        return new HealthStatusResponse(
                overallStatus,
                serviceName,
                Instant.now(clock),
                Collections.unmodifiableMap(dependencies)
        );
    }

    private DependencyHealth checkPostgres() {
        long startNanos = System.nanoTime();
        try (Connection connection = dataSource.getConnection()) {
            boolean valid = connection.isValid(dbValidationTimeoutSeconds);
            long latencyMs = elapsedMillis(startNanos);
            if (valid) {
                return DependencyHealth.up(latencyMs, "PostgreSQL reachable");
            }
            return DependencyHealth.down(latencyMs, "PostgreSQL connection validation failed");
        } catch (Exception ex) {
            long latencyMs = elapsedMillis(startNanos);
            log.warn("PostgreSQL health check failed: {}", ex.getMessage());
            return DependencyHealth.down(latencyMs, "PostgreSQL unreachable");
        }
    }

    private DependencyHealth checkRedis() {
        long startNanos = System.nanoTime();
        try (RedisConnection connection = redisConnectionFactory.getConnection()) {
            String pong = connection.ping();
            long latencyMs = elapsedMillis(startNanos);
            if ("PONG".equalsIgnoreCase(pong)) {
                return DependencyHealth.up(latencyMs, "PONG");
            }
            return DependencyHealth.down(latencyMs, "Unexpected Redis ping response");
        } catch (Exception ex) {
            long latencyMs = elapsedMillis(startNanos);
            log.warn("Redis health check failed: {}", ex.getMessage());
            return DependencyHealth.down(latencyMs, "Redis unreachable");
        }
    }

    private long elapsedMillis(long startNanos) {
        return TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNanos);
    }
}
