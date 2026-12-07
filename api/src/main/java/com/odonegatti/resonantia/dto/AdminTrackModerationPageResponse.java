package com.odonegatti.resonantia.dto;

import java.util.List;

public record AdminTrackModerationPageResponse(
        int page,
        int size,
        long totalTracks,
        int totalPages,
        List<AdminTrackModerationDto> items
) {
}
