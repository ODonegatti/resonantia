package com.odonegatti.resonantia.model;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.UUID;

public record RunEntity(
        UUID id,
        String trackSha256,
        String playerTag,
        int score,
        BigDecimal accuracy,
        int maxCombo,
        int perfectCount,
        int greatCount,
        int offBeatCount,
        String telemetryJson,
        Instant createdAt
) {
}
