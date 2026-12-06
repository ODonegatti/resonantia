package com.odonegatti.resonantia.model;

import java.math.BigDecimal;
import java.time.Instant;

public record TrackCatalogRow(
        String sha256,
        String title,
        String artist,
        String originalFilename,
        String contentType,
        long sizeBytes,
        Double durationSec,
        BigDecimal bpm,
        int playersCount,
        Integer topScore,
        Instant createdAt
) {
}
