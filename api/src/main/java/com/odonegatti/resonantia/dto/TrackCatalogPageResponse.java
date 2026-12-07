package com.odonegatti.resonantia.dto;

import java.util.List;

public record TrackCatalogPageResponse(
        String query,
        int page,
        int size,
        long totalTracks,
        int totalPages,
        List<TrackCatalogItemDto> items
) {
}
