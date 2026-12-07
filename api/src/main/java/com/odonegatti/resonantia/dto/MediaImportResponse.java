package com.odonegatti.resonantia.dto;

import java.time.Instant;
import java.util.UUID;

public record MediaImportResponse(
        UUID importId,
        String status,
        String sourceType,
        String trackSha256,
        UUID jobId,
        String jobStatus,
        String title,
        String artist,
        String streamUrl,
        String chartUrl,
        String statusUrl,
        String moderationStatus,
        String chartAccessToken,
        String errorCode,
        String errorMessage,
        Instant updatedAt
) {
}
