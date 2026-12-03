package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.dto.DependencyHealth;
import com.odonegatti.resonantia.dto.HealthStatusResponse;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.connection.RedisConnection;
import org.springframework.data.redis.connection.RedisConnectionFactory;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.SQLException;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class HealthCheckServiceTest {

    private static final Instant FIXED_NOW = Instant.parse("2026-12-03T20:00:00Z");

    @Mock
    private DataSource dataSource;

    @Mock
    private Connection sqlConnection;

    @Mock
    private RedisConnectionFactory redisConnectionFactory;

    @Mock
    private RedisConnection redisConnection;

    private HealthCheckService healthCheckService;

    @BeforeEach
    void setUp() {
        Clock fixedClock = Clock.fixed(FIXED_NOW, ZoneOffset.UTC);
        healthCheckService = new HealthCheckService(
                dataSource,
                redisConnectionFactory,
                "resonantia-api",
                2,
                fixedClock
        );
    }

    @Test
    void shouldReturnUpWhenPostgresAndRedisAreHealthy() throws Exception {
        when(dataSource.getConnection()).thenReturn(sqlConnection);
        when(sqlConnection.isValid(2)).thenReturn(true);
        when(redisConnectionFactory.getConnection()).thenReturn(redisConnection);
        when(redisConnection.ping()).thenReturn("PONG");

        HealthStatusResponse response = healthCheckService.checkHealth();

        assertThat(response.status()).isEqualTo(DependencyHealth.UP);
        assertThat(response.isUp()).isTrue();
        assertThat(response.service()).isEqualTo("resonantia-api");
        assertThat(response.timestamp()).isEqualTo(FIXED_NOW);
        assertThat(response.dependencies().get("postgres").status()).isEqualTo(DependencyHealth.UP);
        assertThat(response.dependencies().get("redis").status()).isEqualTo(DependencyHealth.UP);
        assertThat(response.dependencies().get("redis").detail()).isEqualTo("PONG");

        verify(sqlConnection).close();
        verify(redisConnection).close();
    }

    @Test
    void shouldReturnDownWhenPostgresThrowsSqlException() throws Exception {
        when(dataSource.getConnection()).thenThrow(new SQLException("Connection refused"));
        when(redisConnectionFactory.getConnection()).thenReturn(redisConnection);
        when(redisConnection.ping()).thenReturn("PONG");

        HealthStatusResponse response = healthCheckService.checkHealth();

        assertThat(response.status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.isUp()).isFalse();
        assertThat(response.dependencies().get("postgres").status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.dependencies().get("postgres").detail()).isEqualTo("PostgreSQL unreachable");
        assertThat(response.dependencies().get("redis").status()).isEqualTo(DependencyHealth.UP);
    }

    @Test
    void shouldReturnDownWhenPostgresValidationReturnsFalse() throws Exception {
        when(dataSource.getConnection()).thenReturn(sqlConnection);
        when(sqlConnection.isValid(2)).thenReturn(false);
        when(redisConnectionFactory.getConnection()).thenReturn(redisConnection);
        when(redisConnection.ping()).thenReturn("PONG");

        HealthStatusResponse response = healthCheckService.checkHealth();

        assertThat(response.status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.dependencies().get("postgres").status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.dependencies().get("postgres").detail()).isEqualTo("PostgreSQL connection validation failed");
        assertThat(response.dependencies().get("redis").status()).isEqualTo(DependencyHealth.UP);
    }

    @Test
    void shouldReturnDownWhenRedisThrowsException() throws Exception {
        when(dataSource.getConnection()).thenReturn(sqlConnection);
        when(sqlConnection.isValid(2)).thenReturn(true);
        when(redisConnectionFactory.getConnection())
                .thenThrow(new RedisConnectionFailureException("Unable to connect to Redis"));

        HealthStatusResponse response = healthCheckService.checkHealth();

        assertThat(response.status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.dependencies().get("postgres").status()).isEqualTo(DependencyHealth.UP);
        assertThat(response.dependencies().get("redis").status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.dependencies().get("redis").detail()).isEqualTo("Redis unreachable");
    }

    @Test
    void shouldReturnDownWhenRedisPingResponseIsUnexpected() throws Exception {
        when(dataSource.getConnection()).thenReturn(sqlConnection);
        when(sqlConnection.isValid(2)).thenReturn(true);
        when(redisConnectionFactory.getConnection()).thenReturn(redisConnection);
        when(redisConnection.ping()).thenReturn("LOADING");

        HealthStatusResponse response = healthCheckService.checkHealth();

        assertThat(response.status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.dependencies().get("postgres").status()).isEqualTo(DependencyHealth.UP);
        assertThat(response.dependencies().get("redis").status()).isEqualTo(DependencyHealth.DOWN);
        assertThat(response.dependencies().get("redis").detail()).isEqualTo("Unexpected Redis ping response");
    }
}
