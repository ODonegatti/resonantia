package com.odonegatti.resonantia.dto;

import java.math.BigDecimal;
import java.time.Instant;

public record TrackCatalogItemDto(
        String trackSha256,
        String title,
        String artist,
        String originalFilename,
        String contentType,
        long sizeBytes,
        Double durationSec,
        BigDecimal bpm,
        boolean hasChart,
        int playersCount,
        Integer topScore,
        String audioUrl,
        String chartUrl,
        Instant createdAt
) {
}
