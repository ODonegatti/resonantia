package com.odonegatti.resonantia.model;

import java.time.Instant;

public record TrackEntity(
        String sha256,
        String title,
        String artist,
        String originalFilename,
        String contentType,
        long sizeBytes,
        Double durationSec,
        Integer sampleRateHz,
        String storagePath,
        Instant createdAt,
        ModerationStatus moderationStatus,
        TrackSourceType sourceType,
        String sourceUrl,
        Instant reviewedAt,
        String rejectionReason
) {
    public TrackEntity(
            String sha256,
            String title,
            String artist,
            String originalFilename,
            String contentType,
            long sizeBytes,
            Double durationSec,
            Integer sampleRateHz,
            String storagePath,
            Instant createdAt
    ) {
        this(
                sha256,
                title,
                artist,
                originalFilename,
                contentType,
                sizeBytes,
                durationSec,
                sampleRateHz,
                storagePath,
                createdAt,
                ModerationStatus.APPROVED,
                TrackSourceType.UPLOAD,
                null,
                null,
                null
        );
    }
}
