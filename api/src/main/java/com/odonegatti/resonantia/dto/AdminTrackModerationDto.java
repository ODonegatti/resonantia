package com.odonegatti.resonantia.dto;

import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackSourceType;

import java.math.BigDecimal;
import java.time.Instant;

public record AdminTrackModerationDto(
        String trackSha256,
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
