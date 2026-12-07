package com.odonegatti.resonantia.exception;

import org.springframework.http.HttpStatus;

public class TrackModerationException extends RuntimeException {

    private final HttpStatus status;
    private final String errorCode;

    public TrackModerationException(HttpStatus status, String errorCode, String message) {
        super(message);
        this.status = status;
        this.errorCode = errorCode;
    }

    public HttpStatus getStatus() {
        return status;
    }

    public String getErrorCode() {
        return errorCode;
    }
}
