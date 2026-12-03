package com.odonegatti.resonantia.dto;

import com.fasterxml.jackson.annotation.JsonIgnore;

public record DependencyHealth(
        String status,
        long latencyMs,
        String detail
) {
    public static final String UP = "UP";
    public static final String DOWN = "DOWN";

    public static DependencyHealth up(long latencyMs, String detail) {
        return new DependencyHealth(UP, latencyMs, detail);
    }

    public static DependencyHealth down(long latencyMs, String detail) {
        return new DependencyHealth(DOWN, latencyMs, detail);
    }

    @JsonIgnore
    public boolean isUp() {
        return UP.equals(status);
    }
}
