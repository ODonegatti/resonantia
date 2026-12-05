package com.odonegatti.resonantia.model;

import java.time.Instant;
import java.util.UUID;

public record AnalysisJobEntity(
        UUID id,
        String trackSha256,
        AnalysisJobStatus status,
        int attemptCount,
        String workerId,
        String streamMessageId,
        String errorCode,
        String errorMessage,
        Integer processingMs,
        Instant createdAt,
        Instant startedAt,
        Instant finishedAt
) {
}
