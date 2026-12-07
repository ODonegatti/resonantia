package com.odonegatti.resonantia.model;

import java.time.Instant;
import java.util.UUID;

public record MediaImportEntity(
        UUID id,
        String sourceType,
        String sourceUrl,
        String canonicalMediaKey,
        String requestedTitle,
        String requestedArtist,
        boolean submittedByAdmin,
        MediaImportStatus status,
        String trackSha256,
        UUID analysisJobId,
        String errorCode,
        String errorMessage,
        Instant createdAt,
        Instant updatedAt,
        Instant finishedAt
) {
}
