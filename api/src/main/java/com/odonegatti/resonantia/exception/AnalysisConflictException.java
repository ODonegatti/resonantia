package com.odonegatti.resonantia.exception;

import com.odonegatti.resonantia.model.AnalysisJobStatus;

import java.util.UUID;

public class AnalysisConflictException extends RuntimeException {

    private final UUID jobId;
    private final String trackSha256;
    private final AnalysisJobStatus status;
    private final String streamUrl;

    public AnalysisConflictException(
            String message,
            UUID jobId,
            String trackSha256,
            AnalysisJobStatus status,
            String streamUrl
    ) {
        super(message);
        this.jobId = jobId;
        this.trackSha256 = trackSha256;
        this.status = status;
        this.streamUrl = streamUrl;
    }

    public UUID getJobId() {
        return jobId;
    }

    public String getTrackSha256() {
        return trackSha256;
    }

    public AnalysisJobStatus getStatus() {
        return status;
    }

    public String getStreamUrl() {
        return streamUrl;
    }
}
