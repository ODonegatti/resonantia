package com.odonegatti.resonantia.dto;

import com.fasterxml.jackson.annotation.JsonIgnore;

import java.time.Instant;
import java.util.Map;

public record HealthStatusResponse(
        String status,
        String service,
        Instant timestamp,
        Map<String, DependencyHealth> dependencies
) {
    @JsonIgnore
    public boolean isUp() {
        return DependencyHealth.UP.equals(status);
    }
}
