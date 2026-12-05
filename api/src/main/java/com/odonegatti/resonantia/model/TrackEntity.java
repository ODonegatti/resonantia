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
        Instant createdAt
) {
}
