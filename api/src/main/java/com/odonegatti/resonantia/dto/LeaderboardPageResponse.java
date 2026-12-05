package com.odonegatti.resonantia.dto;

import java.util.List;

public record LeaderboardPageResponse(
        String trackSha256,
        int page,
        int size,
        long totalPlayers,
        int totalPages,
        List<LeaderboardEntryDto> entries
) {
}
