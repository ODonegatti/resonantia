package com.odonegatti.resonantia.dto;

import com.odonegatti.resonantia.model.AnalysisJobStatus;

import java.time.Instant;
import java.util.UUID;

public record JobStatusEventDto(
        UUID jobId,
        String trackSha256,
        AnalysisJobStatus status,
        String workerId,
        int attemptCount,
        Integer processingMs,
        String errorCode,
        String errorMessage,
        Instant updatedAt
) {
}
