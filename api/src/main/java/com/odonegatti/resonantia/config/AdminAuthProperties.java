package com.odonegatti.resonantia.config;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties(prefix = "resonantia.admin")
public record AdminAuthProperties(
        @NotBlank String username,
        String password,
        String passwordHash,
        @Min(60) long sessionTtlSeconds,
        @NotBlank String cookieName,
        boolean cookieSecure,
        @Min(1) int loginAttemptsPerMinute
) {
}
