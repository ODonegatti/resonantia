package com.odonegatti.resonantia.ratelimit;

public enum RateLimitScope {
    UPLOAD("uploads"),
    RUN("runs");

    private final String keySegment;

    RateLimitScope(String keySegment) {
        this.keySegment = keySegment;
    }

    public String keySegment() {
        return keySegment;
    }
}
