package com.odonegatti.resonantia.model;

public enum MediaImportStatus {
    FETCHING,
    QUEUED,
    COMPLETED,
    FAILED;

    public static MediaImportStatus fromString(String raw) {
        if (raw == null || raw.isBlank()) {
            throw new IllegalArgumentException("MediaImportStatus must not be blank");
        }
        return MediaImportStatus.valueOf(raw.trim().toUpperCase());
    }
}
