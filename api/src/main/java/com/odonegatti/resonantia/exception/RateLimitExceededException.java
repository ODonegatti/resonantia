package com.odonegatti.resonantia.exception;

public class RateLimitExceededException extends RuntimeException {

    private final String scope;
    private final int limit;
    private final long retryAfterSeconds;
    private final long resetEpochSeconds;

    public RateLimitExceededException(
            String scope,
            int limit,
            long retryAfterSeconds,
            long resetEpochSeconds
    ) {
        super("Rate limit exceeded for scope '" + scope + "'. Retry after " + retryAfterSeconds + "s.");
        this.scope = scope;
        this.limit = limit;
        this.retryAfterSeconds = Math.max(1L, retryAfterSeconds);
        this.resetEpochSeconds = resetEpochSeconds;
    }

    public String getScope() {
        return scope;
    }

    public int getLimit() {
        return limit;
    }

    public long getRetryAfterSeconds() {
        return retryAfterSeconds;
    }

    public long getResetEpochSeconds() {
        return resetEpochSeconds;
    }
}
