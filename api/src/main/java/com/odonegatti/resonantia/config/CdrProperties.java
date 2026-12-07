package com.odonegatti.resonantia.config;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties(prefix = "resonantia.cdr")
public record CdrProperties(
        boolean enabled,
        @NotBlank String ffprobeBinary,
        @NotBlank String ffmpegBinary,
        @Min(1) int probeTimeoutSeconds,
        @Min(1) int encodeTimeoutSeconds,
        @Min(1) int maxDurationSeconds,
        @Min(8000) int maxSampleRateHz,
        @Min(1) int maxChannels
) {
    public static CdrProperties defaults() {
        return new CdrProperties(true, "ffprobe", "ffmpeg", 15, 90, 600, 192_000, 8);
    }
}
