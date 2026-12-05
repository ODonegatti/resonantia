package com.odonegatti.resonantia.dto;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

public record LeaderboardEntryDto(
        long rank,
        String playerTag,
        int score,
        BigDecimal accuracy,
        int maxCombo,
        UUID runId,
        Instant achievedAt
) {
}
