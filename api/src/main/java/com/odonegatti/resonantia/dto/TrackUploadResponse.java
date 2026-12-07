package com.odonegatti.resonantia.dto;

import java.util.UUID;

public record TrackUploadResponse(
        String trackSha256,
        UUID jobId,
        String status,
        boolean deduplicated,
        boolean cacheHit,
        String title,
        String artist,
        String streamUrl,
        String chartUrl,
        String moderationStatus,
        String chartAccessToken
) {
    public TrackUploadResponse(
            String trackSha256,
            UUID jobId,
            String status,
            boolean deduplicated,
            boolean cacheHit,
            String title,
            String artist,
            String streamUrl,
            String chartUrl
    ) {
        this(
                trackSha256,
                jobId,
                status,
                deduplicated,
                cacheHit,
                title,
                artist,
                streamUrl,
                chartUrl,
                "APPROVED",
                null
        );
    }
}
