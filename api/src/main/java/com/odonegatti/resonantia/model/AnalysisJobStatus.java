package com.odonegatti.resonantia.model;

import java.util.Locale;

public enum AnalysisJobStatus {
    QUEUED(0, false),
    PROCESSING(1, false),
    COMPLETED(2, true),
    FAILED(2, true);

    private final int progressionOrder;
    private final boolean terminal;

    AnalysisJobStatus(int progressionOrder, boolean terminal) {
        this.progressionOrder = progressionOrder;
        this.terminal = terminal;
    }

    public int progressionOrder() {
        return progressionOrder;
    }

    public boolean isTerminal() {
        return terminal;
    }

    public boolean isActive() {
        return !terminal;
    }

    public static AnalysisJobStatus fromString(String raw) {
        if (raw == null || raw.isBlank()) {
            throw new IllegalArgumentException("Analysis job status must not be blank");
        }
        try {
            return AnalysisJobStatus.valueOf(raw.trim().toUpperCase(Locale.ROOT));
        } catch (IllegalArgumentException ex) {
            throw new IllegalArgumentException("Unsupported analysis job status: " + raw, ex);
        }
    }
}
