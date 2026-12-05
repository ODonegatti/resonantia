package com.odonegatti.resonantia.config;

import jakarta.validation.Valid;
import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties(prefix = "resonantia")
public record ResonantiaProperties(
        @Valid @NotNull HealthProperties health,
        @Valid @NotNull StorageProperties storage,
        @Valid @NotNull RedisProperties redis,
        @Valid @NotNull SseProperties sse,
        @Valid @NotNull RateLimitProperties rateLimit,
        @Valid @NotNull LeaderboardProperties leaderboard,
        @Valid @NotNull RunsProperties runs
) {
    private static final long BYTES_PER_MEGABYTE = 1024L * 1024L;

    public record HealthProperties(
            @Min(1) int dbValidationTimeoutSeconds
    ) {
    }

    public record StorageProperties(
            @NotBlank String audioDir,
            @Min(1) int maxUploadSizeMb
    ) {
        public long maxUploadSizeBytes() {
            return maxUploadSizeMb * BYTES_PER_MEGABYTE;
        }
    }

    public record RedisProperties(
            @NotBlank String streamKey,
            @NotBlank String consumerGroup,
            @NotBlank String dlqKey,
            @Min(1) long chartCacheTtlSeconds,
            @Min(1) long jobSnapshotTtlSeconds,
            @Min(1) long leaderboardCacheTtlSeconds
    ) {
    }

    public record SseProperties(
            @Min(1000) long timeoutMs,
            @Min(1000) long heartbeatIntervalMs
    ) {
        @AssertTrue(message = "heartbeatIntervalMs must be strictly less than timeoutMs")
        public boolean isHeartbeatShorterThanTimeout() {
            return heartbeatIntervalMs < timeoutMs;
        }
    }

    public record RateLimitProperties(
            boolean enabled,
            @Min(1) int uploadsPerMinute,
            @Min(1) int runsPerMinute,
            @Min(1) int windowSeconds,
            boolean trustForwardedFor
    ) {
    }

    public record LeaderboardProperties(
            @Min(1) int defaultPageSize,
            @Min(1) int maxPageSize,
            @Min(1) long emptySentinelTtlSeconds
    ) {
        @AssertTrue(message = "defaultPageSize must be less than or equal to maxPageSize")
        public boolean isDefaultPageSizeWithinMax() {
            return defaultPageSize <= maxPageSize;
        }
    }

    public record RunsProperties(
            @Min(256) int maxTelemetryBytes
    ) {
    }
}
