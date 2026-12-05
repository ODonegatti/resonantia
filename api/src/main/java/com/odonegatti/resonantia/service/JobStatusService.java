package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.RedisKeys;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.JobStatusEventDto;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.dao.DataAccessException;
import org.springframework.data.redis.connection.MessageListener;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.listener.ChannelTopic;
import org.springframework.data.redis.listener.RedisMessageListenerContainer;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Service;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

@Service
public class JobStatusService {

    private static final Logger log = LoggerFactory.getLogger(JobStatusService.class);
    private static final String SSE_EVENT_NAME = "job-status";

    private final AnalysisJobRepository analysisJobRepository;
    private final StringRedisTemplate redisTemplate;
    private final RedisMessageListenerContainer listenerContainer;
    private final ScheduledExecutorService heartbeatScheduler;
    private final JobStatusEventMapper eventMapper;
    private final ResonantiaProperties properties;

    public JobStatusService(
            AnalysisJobRepository analysisJobRepository,
            StringRedisTemplate redisTemplate,
            RedisMessageListenerContainer listenerContainer,
            @Qualifier("sseHeartbeatScheduler") ScheduledExecutorService heartbeatScheduler,
            JobStatusEventMapper eventMapper,
            ResonantiaProperties properties
    ) {
        this.analysisJobRepository = analysisJobRepository;
        this.redisTemplate = redisTemplate;
        this.listenerContainer = listenerContainer;
        this.heartbeatScheduler = heartbeatScheduler;
        this.eventMapper = eventMapper;
        this.properties = properties;
    }

    public JobStatusEventDto getJobStatus(UUID jobId) {
        Optional<JobStatusEventDto> cached = readRedisSnapshot(jobId);
        if (cached.isPresent()) {
            return enrichErrorMessageIfFailed(cached.get());
        }

        AnalysisJobEntity entity = analysisJobRepository.findById(jobId)
                .orElseThrow(() -> new ResourceNotFoundException("AnalysisJob", jobId.toString()));
        return eventMapper.fromEntity(entity);
    }

    public SseEmitter streamJobStatus(UUID jobId) {
        SseEmitter emitter = new SseEmitter(properties.sse().timeoutMs());
        JobSseSession session = new JobSseSession(jobId, emitter);

        // 1. Subscreve no canal Redis Pub/Sub ANTES de ler o snapshot inicial (zero perda de evento)
        ChannelTopic topic = ChannelTopic.of(RedisKeys.jobEventsChannel(jobId));
        MessageListener listener = (message, pattern) -> {
            String rawPayload = new String(message.getBody(), StandardCharsets.UTF_8);
            eventMapper.fromPubSubJson(rawPayload)
                    .map(this::enrichErrorMessageIfFailed)
                    .ifPresent(session::emitEvent);
        };
        session.attachListener(listener, topic);

        emitter.onCompletion(session::cleanup);
        emitter.onTimeout(() -> {
            session.cleanup();
            emitter.complete();
        });
        emitter.onError(err -> session.cleanup());

        // 2. Consulta o estado atual; se não existir, limpa listener imediatamente e retorna 404
        JobStatusEventDto initial;
        try {
            initial = getJobStatus(jobId);
        } catch (RuntimeException ex) {
            session.cleanup();
            throw ex;
        }

        // 3. Emite estado atual; se terminal, fecha imediatamente; se ativo, inicia heartbeats
        session.emitEvent(initial);
        if (!session.isClosed()) {
            session.startHeartbeats(properties.sse().heartbeatIntervalMs());
        }
        return emitter;
    }

    private Optional<JobStatusEventDto> readRedisSnapshot(UUID jobId) {
        try {
            Map<Object, Object> rawHash = redisTemplate.opsForHash().entries(RedisKeys.jobSnapshotKey(jobId));
            return eventMapper.fromRedisHash(jobId, rawHash);
        } catch (DataAccessException ex) {
            log.warn("Redis unavailable while reading job snapshot {}: {}", jobId, ex.getMessage());
            return Optional.empty();
        }
    }

    private JobStatusEventDto enrichErrorMessageIfFailed(JobStatusEventDto event) {
        if (event.status() != AnalysisJobStatus.FAILED || event.errorMessage() != null) {
            return event;
        }
        try {
            return analysisJobRepository.findById(event.jobId())
                    .map(entity -> new JobStatusEventDto(
                            event.jobId(),
                            event.trackSha256() != null ? event.trackSha256() : entity.trackSha256(),
                            event.status(),
                            event.workerId() != null ? event.workerId() : entity.workerId(),
                            Math.max(event.attemptCount(), entity.attemptCount()),
                            event.processingMs() != null ? event.processingMs() : entity.processingMs(),
                            event.errorCode() != null ? event.errorCode() : entity.errorCode(),
                            entity.errorMessage(),
                            event.updatedAt()
                    ))
                    .orElse(event);
        } catch (Exception ex) {
            log.debug("Failed to enrich errorMessage from PG for job {}: {}", event.jobId(), ex.getMessage());
            return event;
        }
    }

    private final class JobSseSession {
        private final UUID jobId;
        private final SseEmitter emitter;
        private final Object sendLock = new Object();
        private final AtomicBoolean closed = new AtomicBoolean(false);

        private AnalysisJobStatus lastEmittedStatus;
        private int lastEmittedAttempt = -1;
        private volatile MessageListener listener;
        private volatile ChannelTopic topic;
        private volatile ScheduledFuture<?> heartbeatTask;

        private JobSseSession(UUID jobId, SseEmitter emitter) {
            this.jobId = jobId;
            this.emitter = emitter;
        }

        private void attachListener(MessageListener listener, ChannelTopic topic) {
            this.listener = listener;
            this.topic = topic;
            try {
                listenerContainer.addMessageListener(listener, topic);
            } catch (Exception ex) {
                log.warn("Failed to attach Redis Pub/Sub listener for job {}: {}", jobId, ex.getMessage());
            }
        }

        private void startHeartbeats(long intervalMs) {
            ScheduledFuture<?> future = heartbeatScheduler.scheduleWithFixedDelay(
                    this::sendHeartbeat,
                    intervalMs,
                    intervalMs,
                    TimeUnit.MILLISECONDS
            );
            this.heartbeatTask = future;
            if (closed.get()) {
                future.cancel(false);
            }
        }

        private void emitEvent(JobStatusEventDto event) {
            synchronized (sendLock) {
                if (closed.get()) {
                    return;
                }
                if (!shouldEmit(event)) {
                    return;
                }
                try {
                    String eventId = event.jobId() + "-" + event.status().name() + "-" + event.attemptCount();
                    emitter.send(SseEmitter.event()
                            .id(eventId)
                            .name(SSE_EVENT_NAME)
                            .data(event, MediaType.APPLICATION_JSON));
                    lastEmittedStatus = event.status();
                    lastEmittedAttempt = event.attemptCount();

                    if (event.status().isTerminal()) {
                        cleanup();
                        emitter.complete();
                    }
                } catch (IOException | IllegalStateException ex) {
                    log.debug("SSE client disconnected for job {}: {}", jobId, ex.getMessage());
                    cleanup();
                    safeComplete();
                }
            }
        }

        private void sendHeartbeat() {
            synchronized (sendLock) {
                if (closed.get()) {
                    return;
                }
                try {
                    emitter.send(SseEmitter.event().comment("keepalive"));
                } catch (IOException | IllegalStateException ex) {
                    log.debug("SSE heartbeat failed (client closed) for job {}: {}", jobId, ex.getMessage());
                    cleanup();
                    safeComplete();
                }
            }
        }

        private boolean shouldEmit(JobStatusEventDto candidate) {
            if (lastEmittedStatus == null) {
                return true;
            }
            int currentOrder = lastEmittedStatus.progressionOrder();
            int nextOrder = candidate.status().progressionOrder();
            if (nextOrder < currentOrder) {
                return false;
            }
            if (candidate.status() == lastEmittedStatus && candidate.attemptCount() <= lastEmittedAttempt) {
                return false;
            }
            return true;
        }

        private boolean isClosed() {
            return closed.get();
        }

        private void cleanup() {
            if (!closed.compareAndSet(false, true)) {
                return;
            }
            ScheduledFuture<?> task = this.heartbeatTask;
            if (task != null) {
                task.cancel(false);
            }
            MessageListener currentListener = this.listener;
            ChannelTopic currentTopic = this.topic;
            if (currentListener != null && currentTopic != null) {
                try {
                    listenerContainer.removeMessageListener(currentListener, currentTopic);
                } catch (Exception ex) {
                    log.debug("Failed to detach Redis Pub/Sub listener for job {}: {}", jobId, ex.getMessage());
                }
            }
        }

        private void safeComplete() {
            try {
                emitter.complete();
            } catch (Exception ignored) {
                // Emitter already completed or aborted
            }
        }
    }
}
