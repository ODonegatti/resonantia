package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.dto.JobStatusEventDto;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.time.Instant;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

@Component
public class JobStatusEventMapper {

    private final ObjectMapper objectMapper;

    public JobStatusEventMapper(ObjectMapper objectMapper) {
        this.objectMapper = objectMapper;
    }

    public JobStatusEventDto fromEntity(AnalysisJobEntity entity) {
        Instant updatedAt = entity.finishedAt() != null
                ? entity.finishedAt()
                : (entity.startedAt() != null ? entity.startedAt() : entity.createdAt());

        return new JobStatusEventDto(
                entity.id(),
                entity.trackSha256(),
                entity.status(),
                blankToNull(entity.workerId()),
                entity.attemptCount(),
                entity.processingMs(),
                blankToNull(entity.errorCode()),
                blankToNull(entity.errorMessage()),
                updatedAt
        );
    }

    public Optional<JobStatusEventDto> fromRedisHash(UUID fallbackJobId, Map<Object, Object> rawHash) {
        if (rawHash == null || rawHash.isEmpty()) {
            return Optional.empty();
        }
        String rawStatus = stringValue(rawHash.get("status"));
        if (rawStatus == null) {
            return Optional.empty();
        }

        String rawJobId = stringValue(rawHash.get("job_id"));
        UUID jobId = rawJobId != null ? UUID.fromString(rawJobId) : fallbackJobId;
        String sha256 = stringValue(rawHash.get("sha256"));
        AnalysisJobStatus status = AnalysisJobStatus.fromString(rawStatus);
        String workerId = stringValue(rawHash.get("worker_id"));
        int attempt = parseIntOrDefault(stringValue(rawHash.get("attempt")), 0);
        Integer processingMs = parseNullableInt(stringValue(rawHash.get("processing_ms")));
        String errorCode = stringValue(rawHash.get("error_code"));
        Instant updatedAt = parseInstantOrNow(stringValue(rawHash.get("updated_at")));

        return Optional.of(new JobStatusEventDto(
                jobId,
                sha256,
                status,
                workerId,
                attempt,
                processingMs,
                errorCode,
                null,
                updatedAt
        ));
    }

    public Optional<JobStatusEventDto> fromPubSubJson(String rawJson) {
        if (rawJson == null || rawJson.isBlank()) {
            return Optional.empty();
        }
        try {
            JsonNode root = objectMapper.readTree(rawJson);
            String rawJobId = textOrNull(root, "job_id");
            String rawStatus = textOrNull(root, "status");
            if (rawJobId == null || rawStatus == null) {
                return Optional.empty();
            }

            UUID jobId = UUID.fromString(rawJobId);
            String sha256 = textOrNull(root, "sha256");
            AnalysisJobStatus status = AnalysisJobStatus.fromString(rawStatus);
            String workerId = textOrNull(root, "worker_id");
            int attempt = root.hasNonNull("attempt") ? root.get("attempt").asInt(0) : 0;
            Integer processingMs = root.hasNonNull("processing_ms") ? root.get("processing_ms").asInt() : null;
            String errorCode = textOrNull(root, "error_code");
            Instant updatedAt = parseInstantOrNow(textOrNull(root, "updated_at"));

            return Optional.of(new JobStatusEventDto(
                    jobId,
                    sha256,
                    status,
                    workerId,
                    attempt,
                    processingMs,
                    errorCode,
                    null,
                    updatedAt
            ));
        } catch (IOException | IllegalArgumentException ex) {
            return Optional.empty();
        }
    }

    private static String textOrNull(JsonNode root, String field) {
        if (!root.hasNonNull(field)) {
            return null;
        }
        return blankToNull(root.get(field).asText());
    }

    private static String stringValue(Object raw) {
        return raw == null ? null : blankToNull(raw.toString());
    }

    private static String blankToNull(String value) {
        if (value == null || value.isBlank()) {
            return null;
        }
        return value.trim();
    }

    private static int parseIntOrDefault(String raw, int defaultVal) {
        if (raw == null) {
            return defaultVal;
        }
        try {
            return Integer.parseInt(raw);
        } catch (NumberFormatException ex) {
            return defaultVal;
        }
    }

    private static Integer parseNullableInt(String raw) {
        if (raw == null) {
            return null;
        }
        try {
            return Integer.valueOf(raw);
        } catch (NumberFormatException ex) {
            return null;
        }
    }

    private static Instant parseInstantOrNow(String raw) {
        if (raw == null) {
            return Instant.now();
        }
        try {
            return Instant.parse(raw);
        } catch (RuntimeException ex) {
            return Instant.now();
        }
    }
}
