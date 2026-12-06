package com.odonegatti.resonantia.config;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties(prefix = "resonantia.tiktok")
public record TikTokImportProperties(
        boolean enabled,
        @NotBlank String extractorUrl,
        @Min(1000) long timeoutMs,
        @Min(30) int maxDurationSeconds
) {
}
