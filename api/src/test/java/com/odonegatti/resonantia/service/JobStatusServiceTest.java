package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.JobStatusEventDto;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InOrder;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.connection.DefaultMessage;
import org.springframework.data.redis.connection.MessageListener;
import org.springframework.data.redis.core.HashOperations;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.listener.ChannelTopic;
import org.springframework.data.redis.listener.RedisMessageListenerContainer;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class JobStatusServiceTest {

    private static final String SHA = "a".repeat(64);
    private static final Instant NOW = Instant.parse("2026-12-05T21:40:00Z");

    @Mock
    private AnalysisJobRepository analysisJobRepository;
    @Mock
    private StringRedisTemplate redisTemplate;
    @Mock
    private HashOperations<String, Object, Object> hashOps;
    @Mock
    private RedisMessageListenerContainer listenerContainer;
    @Mock
    private ScheduledExecutorService heartbeatScheduler;

    private JobStatusService service;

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
        service = new JobStatusService(
                analysisJobRepository,
                redisTemplate,
                listenerContainer,
                heartbeatScheduler,
                new JobStatusEventMapper(new ObjectMapper()),
                props
        );
    }

    @Test
    void shouldFallbackToPostgresWhenRedisSnapshotMissingOrUnavailable() {
        UUID jobId = UUID.randomUUID();
        when(redisTemplate.opsForHash()).thenThrow(new RedisConnectionFailureException("down"));
        when(analysisJobRepository.findById(jobId)).thenReturn(Optional.of(
                new AnalysisJobEntity(jobId, SHA, AnalysisJobStatus.PROCESSING, 1, "worker-1", "1-0", null, null, null, NOW, NOW, null)
        ));

        JobStatusEventDto dto = service.getJobStatus(jobId);

        assertThat(dto.jobId()).isEqualTo(jobId);
        assertThat(dto.status()).isEqualTo(AnalysisJobStatus.PROCESSING);
        assertThat(dto.workerId()).isEqualTo("worker-1");
    }

    @Test
    void shouldEnrichFailedRedisSnapshotWithErrorMessageFromPostgres() {
        UUID jobId = UUID.randomUUID();
        when(redisTemplate.opsForHash()).thenReturn(hashOps);
        when(hashOps.entries("resonantia:job:" + jobId)).thenReturn(Map.of(
                "job_id", jobId.toString(),
                "sha256", SHA,
                "status", "FAILED",
                "worker_id", "worker-1",
                "attempt", "1",
                "processing_ms", "",
                "error_code", "AUDIO_DECODE_FAILED",
                "updated_at", NOW.toString()
        ));
        when(analysisJobRepository.findById(jobId)).thenReturn(Optional.of(
                new AnalysisJobEntity(jobId, SHA, AnalysisJobStatus.FAILED, 1, "worker-1", "1-0",
                        "AUDIO_DECODE_FAILED", "Corrupt file header", null, NOW, NOW, NOW)
        ));

        JobStatusEventDto dto = service.getJobStatus(jobId);

        assertThat(dto.status()).isEqualTo(AnalysisJobStatus.FAILED);
        assertThat(dto.errorCode()).isEqualTo("AUDIO_DECODE_FAILED");
        assertThat(dto.errorMessage()).isEqualTo("Corrupt file header");
    }

    @Test
    void shouldCleanUpListenerImmediatelyWhenStreamingUnknownJob404() {
        UUID missingJobId = UUID.randomUUID();
        when(redisTemplate.opsForHash()).thenReturn(hashOps);
        when(hashOps.entries("resonantia:job:" + missingJobId)).thenReturn(Map.of());
        when(analysisJobRepository.findById(missingJobId)).thenReturn(Optional.empty());

        assertThatThrownBy(() -> service.streamJobStatus(missingJobId))
                .isInstanceOf(ResourceNotFoundException.class);

        ArgumentCaptor<MessageListener> listenerCaptor = ArgumentCaptor.forClass(MessageListener.class);
        ChannelTopic expectedTopic = ChannelTopic.of("resonantia:jobs:" + missingJobId + ":events");
        InOrder order = inOrder(listenerContainer, hashOps, analysisJobRepository);
        order.verify(listenerContainer).addMessageListener(listenerCaptor.capture(), eq(expectedTopic));
        order.verify(hashOps).entries("resonantia:job:" + missingJobId);
        order.verify(analysisJobRepository).findById(missingJobId);
        order.verify(listenerContainer).removeMessageListener(listenerCaptor.getValue(), expectedTopic);
        verify(heartbeatScheduler, never()).scheduleWithFixedDelay(any(), anyLong(), anyLong(), any());
    }

    @Test
    void shouldDetachListenerImmediatelyWithoutHeartbeatsWhenJobAlreadyCompleted() {
        UUID jobId = UUID.randomUUID();
        when(redisTemplate.opsForHash()).thenReturn(hashOps);
        when(hashOps.entries("resonantia:job:" + jobId)).thenReturn(Map.of(
                "job_id", jobId.toString(),
                "sha256", SHA,
                "status", "COMPLETED",
                "worker_id", "worker-1",
                "attempt", "1",
                "processing_ms", "150",
                "error_code", "",
                "updated_at", NOW.toString()
        ));

        SseEmitter emitter = service.streamJobStatus(jobId);

        assertThat(emitter).isNotNull();
        verify(listenerContainer).addMessageListener(any(MessageListener.class), eq(ChannelTopic.of("resonantia:jobs:" + jobId + ":events")));
        verify(listenerContainer).removeMessageListener(any(MessageListener.class), eq(ChannelTopic.of("resonantia:jobs:" + jobId + ":events")));
        verify(heartbeatScheduler, never()).scheduleWithFixedDelay(any(), anyLong(), anyLong(), any());
    }

    @Test
    void shouldStreamPubSubTransitionsAndCleanUpOnTerminalEvent() {
        UUID jobId = UUID.randomUUID();
        when(redisTemplate.opsForHash()).thenReturn(hashOps);
        when(hashOps.entries("resonantia:job:" + jobId)).thenReturn(Map.of(
                "job_id", jobId.toString(),
                "sha256", SHA,
                "status", "QUEUED",
                "worker_id", "",
                "attempt", "0",
                "processing_ms", "",
                "error_code", "",
                "updated_at", NOW.toString()
        ));
        ScheduledFuture<?> mockFuture = mock(ScheduledFuture.class);
        doReturn(mockFuture).when(heartbeatScheduler)
                .scheduleWithFixedDelay(any(Runnable.class), eq(15_000L), eq(15_000L), eq(TimeUnit.MILLISECONDS));

        SseEmitter emitter = service.streamJobStatus(jobId);
        assertThat(emitter).isNotNull();

        ArgumentCaptor<MessageListener> listenerCaptor = ArgumentCaptor.forClass(MessageListener.class);
        ChannelTopic expectedTopic = ChannelTopic.of("resonantia:jobs:" + jobId + ":events");
        verify(listenerContainer).addMessageListener(listenerCaptor.capture(), eq(expectedTopic));

        String completedJson = """
                {"job_id":"%s","sha256":"%s","status":"COMPLETED","worker_id":"worker-2","attempt":1,"processing_ms":210,"error_code":null,"updated_at":"2026-12-05T21:40:02Z"}
                """.formatted(jobId, SHA);
        listenerCaptor.getValue().onMessage(
                new DefaultMessage(expectedTopic.getTopic().getBytes(StandardCharsets.UTF_8), completedJson.getBytes(StandardCharsets.UTF_8)),
                null
        );

        verify(listenerContainer).removeMessageListener(listenerCaptor.getValue(), expectedTopic);
        verify(mockFuture).cancel(false);
    }
}
