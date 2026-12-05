package com.odonegatti.resonantia.dto;

import java.time.Instant;
import java.util.UUID;

public record SubmitRunResponse(
        UUID runId,
        String trackSha256,
        String playerTag,
        int score,
        int bestScore,
        long rank,
        boolean personalBest,
        Instant createdAt
) {
}
