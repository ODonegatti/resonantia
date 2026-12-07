package com.odonegatti.resonantia.model;

import java.math.BigDecimal;
import java.time.Instant;

public record AdminTrackModerationRow(
        String sha256,
        String title,
        String artist,
        TrackSourceType sourceType,
        String sourceUrl,
        ModerationStatus moderationStatus,
        Double durationSec,
        BigDecimal bpm,
        boolean hasChart,
        long sizeBytes,
        Instant createdAt,
        Instant reviewedAt,
        String rejectionReason
) {
}
