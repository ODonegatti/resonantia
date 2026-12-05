package com.odonegatti.resonantia.model;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

public record PlayerBestRun(
        UUID runId,
        String trackSha256,
        String playerTag,
        int score,
        BigDecimal accuracy,
        int maxCombo,
        Instant achievedAt
) {
}
