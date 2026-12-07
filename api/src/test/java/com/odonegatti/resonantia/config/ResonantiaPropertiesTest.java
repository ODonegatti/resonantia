package com.odonegatti.resonantia.config;

import org.junit.jupiter.api.Test;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.env.YamlPropertySourceLoader;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.env.PropertySource;
import org.springframework.core.io.ClassPathResource;

import java.io.IOException;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;

class ResonantiaPropertiesTest {

    private final ApplicationContextRunner contextRunner = new ApplicationContextRunner()
            .withUserConfiguration(PropertiesTestConfig.class)
            .withInitializer(ctx -> {
                try {
                    List<PropertySource<?>> sources = new YamlPropertySourceLoader()
                            .load("application", new ClassPathResource("application.yml"));
                    sources.forEach(ctx.getEnvironment().getPropertySources()::addLast);
                } catch (IOException ex) {
                    throw new IllegalStateException("Failed to load application.yml", ex);
                }
            });

    @Test
    void shouldBindDefaultPropertiesFromApplicationYml() {
        contextRunner.run(context -> {
            assertThat(context).hasNotFailed();
            ResonantiaProperties props = context.getBean(ResonantiaProperties.class);

            assertThat(context.getEnvironment().getProperty("spring.servlet.multipart.file-size-threshold"))
                    .isEqualTo("2MB");

            assertThat(props.health().dbValidationTimeoutSeconds()).isEqualTo(2);
            assertThat(props.storage().audioDir()).isEqualTo("/data/uploads");
            assertThat(props.storage().maxUploadSizeMb()).isEqualTo(30);
            assertThat(props.storage().maxUploadSizeBytes()).isEqualTo(30L * 1024L * 1024L);

            assertThat(props.redis().streamKey()).isEqualTo("resonantia:tracks:stream");
            assertThat(props.redis().consumerGroup()).isEqualTo("audio-workers");
            assertThat(props.redis().dlqKey()).isEqualTo("resonantia:tracks:dlq");
            assertThat(props.redis().chartCacheTtlSeconds()).isEqualTo(86_400L);
            assertThat(props.redis().jobSnapshotTtlSeconds()).isEqualTo(86_400L);
            assertThat(props.redis().leaderboardCacheTtlSeconds()).isEqualTo(3_600L);

            assertThat(props.sse().timeoutMs()).isEqualTo(300_000L);
            assertThat(props.sse().heartbeatIntervalMs()).isEqualTo(15_000L);

            assertThat(props.rateLimit().enabled()).isTrue();
            assertThat(props.rateLimit().uploadsPerMinute()).isEqualTo(5);
            assertThat(props.rateLimit().runsPerMinute()).isEqualTo(30);
            assertThat(props.rateLimit().windowSeconds()).isEqualTo(60);
            assertThat(props.rateLimit().trustForwardedFor()).isTrue();

            assertThat(props.leaderboard().defaultPageSize()).isEqualTo(20);
            assertThat(props.leaderboard().maxPageSize()).isEqualTo(100);
            assertThat(props.leaderboard().emptySentinelTtlSeconds()).isEqualTo(60L);

            assertThat(props.runs().maxTelemetryBytes()).isEqualTo(16_384);
        });
    }

    @Test
    void shouldRejectInvalidRateLimitConfigurationAtStartup() {
        contextRunner
                .withPropertyValues("resonantia.rate-limit.uploads-per-minute=0")
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void shouldRejectSseHeartbeatGreaterOrEqualToTimeout() {
        contextRunner
                .withPropertyValues(
                        "resonantia.sse.timeout-ms=10000",
                        "resonantia.sse.heartbeat-interval-ms=10000"
                )
                .run(context -> assertThat(context).hasFailed());
    }

    @Test
    void shouldRejectLeaderboardDefaultPageSizeGreaterThanMax() {
        contextRunner
                .withPropertyValues(
                        "resonantia.leaderboard.default-page-size=150",
                        "resonantia.leaderboard.max-page-size=100"
                )
                .run(context -> assertThat(context).hasFailed());
    }

    @Configuration
    @EnableConfigurationProperties(ResonantiaProperties.class)
    static class PropertiesTestConfig {
    }
}
