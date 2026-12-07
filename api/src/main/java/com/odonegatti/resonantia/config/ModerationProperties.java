package com.odonegatti.resonantia.config;

import jakarta.validation.constraints.Min;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties(prefix = "resonantia.moderation")
public record ModerationProperties(
        boolean requireApproval,
        boolean communityUploadsEnabled,
        @Min(1) int maxPendingTracks,
        String chartAccessSecret,
        @Min(60) long chartAccessTtlSeconds
) {
}
