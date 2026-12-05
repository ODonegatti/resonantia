package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.dto.JobStatusEventDto;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import org.junit.jupiter.api.Test;

import java.time.Instant;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

class JobStatusEventMapperTest {

    private final JobStatusEventMapper mapper = new JobStatusEventMapper(new ObjectMapper());

    @Test
    void shouldConvertWorkerSnakeCaseRedisHashAndBlankStringsToNull() {
        UUID jobId = UUID.fromString("33333333-3333-3333-3333-333333333333");
        String sha = "a".repeat(64);
        Map<Object, Object> rawHash = Map.of(
                "job_id", jobId.toString(),
                "sha256", sha,
                "status", "PROCESSING",
                "worker_id", "worker-abc",
                "attempt", "1",
                "processing_ms", "",
                "error_code", "",
                "updated_at", "2026-12-05T21:30:00Z"
        );

        Optional<JobStatusEventDto> mapped = mapper.fromRedisHash(jobId, rawHash);

        assertThat(mapped).isPresent();
        JobStatusEventDto dto = mapped.get();
        assertThat(dto.jobId()).isEqualTo(jobId);
        assertThat(dto.trackSha256()).isEqualTo(sha);
        assertThat(dto.status()).isEqualTo(AnalysisJobStatus.PROCESSING);
        assertThat(dto.workerId()).isEqualTo("worker-abc");
        assertThat(dto.attemptCount()).isEqualTo(1);
        assertThat(dto.processingMs()).isNull();
        assertThat(dto.errorCode()).isNull();
        assertThat(dto.updatedAt()).isEqualTo(Instant.parse("2026-12-05T21:30:00Z"));
    }

    @Test
    void shouldConvertWorkerPubSubJsonToCanonicalCamelCaseDto() {
        UUID jobId = UUID.fromString("44444444-4444-4444-4444-444444444444");
        String sha = "b".repeat(64);
        String workerJson = """
                {"job_id":"%s","sha256":"%s","status":"COMPLETED","worker_id":"worker-1","attempt":2,"processing_ms":412,"error_code":null,"updated_at":"2026-12-05T21:31:05Z"}
                """.formatted(jobId, sha);

        Optional<JobStatusEventDto> mapped = mapper.fromPubSubJson(workerJson);

        assertThat(mapped).isPresent();
        JobStatusEventDto dto = mapped.get();
        assertThat(dto.jobId()).isEqualTo(jobId);
        assertThat(dto.trackSha256()).isEqualTo(sha);
        assertThat(dto.status()).isEqualTo(AnalysisJobStatus.COMPLETED);
        assertThat(dto.attemptCount()).isEqualTo(2);
        assertThat(dto.processingMs()).isEqualTo(412);
        assertThat(dto.errorCode()).isNull();
    }

    @Test
    void shouldMapEntityWithMostRecentTimestamp() {
        UUID jobId = UUID.randomUUID();
        Instant created = Instant.parse("2026-12-05T21:00:00Z");
        Instant finished = Instant.parse("2026-12-05T21:00:02Z");
        AnalysisJobEntity entity = new AnalysisJobEntity(
                jobId, "c".repeat(64), AnalysisJobStatus.FAILED, 3, "worker-2", "1-0",
                "AUDIO_DECODE_FAILED", "Corrupt MP3", 95, created, created, finished
        );

        JobStatusEventDto dto = mapper.fromEntity(entity);

        assertThat(dto.status()).isEqualTo(AnalysisJobStatus.FAILED);
        assertThat(dto.errorCode()).isEqualTo("AUDIO_DECODE_FAILED");
        assertThat(dto.errorMessage()).isEqualTo("Corrupt MP3");
        assertThat(dto.updatedAt()).isEqualTo(finished);
    }
}
