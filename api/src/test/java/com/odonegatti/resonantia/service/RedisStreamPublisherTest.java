package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.exception.QueuePublishException;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.connection.stream.RecordId;
import org.springframework.data.redis.connection.stream.StringRecord;
import org.springframework.data.redis.core.HashOperations;
import org.springframework.data.redis.core.StreamOperations;
import org.springframework.data.redis.core.StringRedisTemplate;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.Map;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class RedisStreamPublisherTest {

    @Mock
    private StringRedisTemplate redisTemplate;
    @Mock
    private HashOperations<String, Object, Object> hashOps;
    @Mock
    private StreamOperations<String, Object, Object> streamOps;

    private RedisStreamPublisher publisher;

    @BeforeEach
    void setUp() {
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
        Clock fixedClock = Clock.fixed(Instant.parse("2026-12-05T21:15:30Z"), ZoneOffset.UTC);
        publisher = new RedisStreamPublisher(redisTemplate, props, fixedClock);
    }

    @Test
    void shouldWriteQueuedSnapshotAndPublishExactWorkerStreamFields() {
        UUID jobId = UUID.fromString("11111111-1111-1111-1111-111111111111");
        String sha = "d".repeat(64);
        String path = "dd/" + sha + ".mp3";

        when(redisTemplate.opsForHash()).thenReturn(hashOps);
        when(redisTemplate.opsForStream()).thenReturn(streamOps);
        when(streamOps.add(any(StringRecord.class))).thenReturn(RecordId.of("1733440000-0"));

        String streamId = publisher.publishTrackAnalysisJob(jobId, sha, path, "Hymn", "Artist");

        assertThat(streamId).isEqualTo("1733440000-0");

        verify(hashOps).putAll(eq("resonantia:job:" + jobId), eq(Map.of(
                "job_id", jobId.toString(),
                "sha256", sha,
                "status", "QUEUED",
                "worker_id", "",
                "attempt", "0",
                "processing_ms", "",
                "error_code", "",
                "updated_at", "2026-12-05T21:15:30Z"
        )));
        verify(redisTemplate).expire("resonantia:job:" + jobId, Duration.ofSeconds(86_400));

        ArgumentCaptor<StringRecord> captor = ArgumentCaptor.forClass(StringRecord.class);
        verify(streamOps).add(captor.capture());
        StringRecord sent = captor.getValue();
        assertThat(sent.getStream()).isEqualTo("resonantia:tracks:stream");
        assertThat(sent.getValue()).containsExactlyInAnyOrderEntriesOf(Map.of(
                "job_id", jobId.toString(),
                "sha256", sha,
                "audio_path", path,
                "title", "Hymn",
                "artist", "Artist",
                "cache_chart", "true"
        ));

        UUID pendingJobId = UUID.fromString("22222222-2222-2222-2222-222222222222");
        publisher.publishTrackAnalysisJob(pendingJobId, sha, path, "Pending Hymn", "Indie", false);
        verify(streamOps, org.mockito.Mockito.times(2)).add(captor.capture());
        assertThat(captor.getValue().getValue().get("cache_chart")).isEqualTo("false");
    }

    @Test
    void shouldWrapRedisFailureIntoQueuePublishExceptionAndDegradeCacheCheckSafely() {
        when(redisTemplate.hasKey("resonantia:chart:" + "e".repeat(64)))
                .thenThrow(new RedisConnectionFailureException("down"));
        assertThat(publisher.hasCachedChart("e".repeat(64))).isFalse();

        when(redisTemplate.opsForHash()).thenThrow(new RedisConnectionFailureException("down"));
        assertThatThrownBy(() -> publisher.publishTrackAnalysisJob(
                UUID.randomUUID(), "e".repeat(64), "ee/" + "e".repeat(64) + ".wav", "T", "A"
        )).isInstanceOf(QueuePublishException.class);
    }
}
