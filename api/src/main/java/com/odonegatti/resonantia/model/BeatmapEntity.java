package com.odonegatti.resonantia.model;

import java.math.BigDecimal;
import java.time.Instant;

public record BeatmapEntity(
        String trackSha256,
        String schemaVersion,
        String modelVersion,
        String modelSha256,
        long seed,
        BigDecimal bpm,
        String chartJson,
        Instant generatedAt
) {
}
