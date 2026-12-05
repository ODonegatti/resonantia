package com.odonegatti.resonantia.dto;

import jakarta.validation.constraints.DecimalMax;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;

import java.math.BigDecimal;
import java.util.Map;

public record SubmitRunRequest(
        @NotBlank(message = "playerTag is required")
        @Pattern(regexp = "^[A-Za-z0-9_-]{2,32}$", message = "playerTag must be 2-32 alphanumeric, '_' or '-' characters")
        String playerTag,
        @NotNull(message = "score is required")
        @Min(value = 0, message = "score must be >= 0")
        Integer score,
        @NotNull(message = "accuracy is required")
        @DecimalMin(value = "0.00", message = "accuracy must be >= 0.00")
        @DecimalMax(value = "100.00", message = "accuracy must be <= 100.00")
        BigDecimal accuracy,
        @NotNull(message = "maxCombo is required")
        @Min(value = 0, message = "maxCombo must be >= 0")
        Integer maxCombo,
        @NotNull(message = "perfectCount is required")
        @Min(value = 0, message = "perfectCount must be >= 0")
        Integer perfectCount,
        @NotNull(message = "greatCount is required")
        @Min(value = 0, message = "greatCount must be >= 0")
        Integer greatCount,
        @NotNull(message = "offBeatCount is required")
        @Min(value = 0, message = "offBeatCount must be >= 0")
        Integer offBeatCount,
        Map<String, Object> telemetryJson
) {
}
