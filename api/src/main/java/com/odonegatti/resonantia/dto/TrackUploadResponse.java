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
        String chartUrl
) {
}
