package com.odonegatti.resonantia.dto;

import com.odonegatti.resonantia.model.AnalysisJobStatus;

import java.time.Instant;
import java.util.UUID;

public record TrackMetadataResponse(
        String sha256,
        String title,
        String artist,
        String originalFilename,
        String contentType,
        long sizeBytes,
        Double durationSec,
        Integer sampleRateHz,
        boolean hasChart,
        String chartUrl,
        UUID latestJobId,
        AnalysisJobStatus latestJobStatus,
        String streamUrl,
        Instant createdAt
) {
}
