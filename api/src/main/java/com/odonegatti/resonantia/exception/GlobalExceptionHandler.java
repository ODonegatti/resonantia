package com.odonegatti.resonantia.exception;

import jakarta.validation.ConstraintViolationException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.MissingServletRequestParameterException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.context.request.async.AsyncRequestNotUsableException;
import org.springframework.web.context.request.async.AsyncRequestTimeoutException;
import org.springframework.web.method.annotation.HandlerMethodValidationException;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;
import org.springframework.web.multipart.MaxUploadSizeExceededException;
import org.springframework.web.multipart.support.MissingServletRequestPartException;

import java.net.URI;
import java.time.Instant;
import java.util.List;

@RestControllerAdvice
public class GlobalExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(GlobalExceptionHandler.class);

    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ProblemDetail handleValidation(MethodArgumentNotValidException ex) {
        ProblemDetail problem = createProblem(
                HttpStatus.BAD_REQUEST,
                "https://resonantia.dev/errors/validation",
                "Validation Error",
                "Request validation failed"
        );
        List<String> fieldErrors = ex.getBindingResult().getFieldErrors().stream()
                .map(error -> error.getField() + ": " + error.getDefaultMessage())
                .toList();
        problem.setProperty("errors", fieldErrors);
        return problem;
    }

    @ExceptionHandler(HandlerMethodValidationException.class)
    public ProblemDetail handleMethodValidation(HandlerMethodValidationException ex) {
        ProblemDetail problem = createProblem(
                HttpStatus.BAD_REQUEST,
                "https://resonantia.dev/errors/validation",
                "Validation Error",
                "Request parameter validation failed"
        );
        List<String> errors = ex.getAllErrors().stream()
                .map(error -> error.getDefaultMessage() != null ? error.getDefaultMessage() : error.toString())
                .toList();
        problem.setProperty("errors", errors);
        return problem;
    }

    @ExceptionHandler(ConstraintViolationException.class)
    public ProblemDetail handleConstraintViolation(ConstraintViolationException ex) {
        ProblemDetail problem = createProblem(
                HttpStatus.BAD_REQUEST,
                "https://resonantia.dev/errors/validation",
                "Validation Error",
                "Constraint validation failed"
        );
        List<String> errors = ex.getConstraintViolations().stream()
                .map(v -> v.getPropertyPath() + ": " + v.getMessage())
                .toList();
        problem.setProperty("errors", errors);
        return problem;
    }

    @ExceptionHandler({
            MethodArgumentTypeMismatchException.class,
            MissingServletRequestParameterException.class,
            MissingServletRequestPartException.class,
            HttpMessageNotReadableException.class
    })
    public ProblemDetail handleBadRequest(Exception ex) {
        String detail = switch (ex) {
            case MethodArgumentTypeMismatchException mismatch ->
                    "Invalid value for parameter '" + mismatch.getName() + "'";
            case MissingServletRequestParameterException missingParam ->
                    "Required parameter '" + missingParam.getParameterName() + "' is missing";
            case MissingServletRequestPartException missingPart ->
                    "Required multipart part '" + missingPart.getRequestPartName() + "' is missing";
            case HttpMessageNotReadableException ignored ->
                    "Malformed JSON request body";
            default -> "Invalid request";
        };
        return createProblem(
                HttpStatus.BAD_REQUEST,
                "https://resonantia.dev/errors/bad-request",
                "Bad Request",
                detail
        );
    }

    @ExceptionHandler(IllegalArgumentException.class)
    public ProblemDetail handleIllegalArgument(IllegalArgumentException ex) {
        return createProblem(
                HttpStatus.BAD_REQUEST,
                "https://resonantia.dev/errors/invalid-argument",
                "Invalid Argument",
                ex.getMessage()
        );
    }

    @ExceptionHandler(ResourceNotFoundException.class)
    public ProblemDetail handleNotFound(ResourceNotFoundException ex) {
        ProblemDetail problem = createProblem(
                HttpStatus.NOT_FOUND,
                "https://resonantia.dev/errors/not-found",
                "Resource Not Found",
                ex.getMessage()
        );
        problem.setProperty("resourceType", ex.getResourceType());
        problem.setProperty("resourceId", ex.getResourceId());
        return problem;
    }

    @ExceptionHandler(AnalysisConflictException.class)
    public ProblemDetail handleAnalysisConflict(AnalysisConflictException ex) {
        ProblemDetail problem = createProblem(
                HttpStatus.CONFLICT,
                "https://resonantia.dev/errors/analysis-in-progress",
                "Analysis Not Ready",
                ex.getMessage()
        );
        if (ex.getJobId() != null) {
            problem.setProperty("jobId", ex.getJobId().toString());
        }
        if (ex.getTrackSha256() != null) {
            problem.setProperty("trackSha256", ex.getTrackSha256());
        }
        if (ex.getStatus() != null) {
            problem.setProperty("jobStatus", ex.getStatus().name());
        }
        if (ex.getStreamUrl() != null) {
            problem.setProperty("streamUrl", ex.getStreamUrl());
        }
        return problem;
    }

    @ExceptionHandler(MaxUploadSizeExceededException.class)
    public ProblemDetail handleMaxUploadSize(MaxUploadSizeExceededException ex) {
        return createProblem(
                HttpStatus.PAYLOAD_TOO_LARGE,
                "https://resonantia.dev/errors/payload-too-large",
                "Payload Too Large",
                "Uploaded audio file exceeds maximum allowed size"
        );
    }

    @ExceptionHandler(UnsupportedAudioMediaException.class)
    public ProblemDetail handleUnsupportedAudio(UnsupportedAudioMediaException ex) {
        return createProblem(
                HttpStatus.UNSUPPORTED_MEDIA_TYPE,
                "https://resonantia.dev/errors/unsupported-media-type",
                "Unsupported Audio Format",
                ex.getMessage()
        );
    }

    @ExceptionHandler(RateLimitExceededException.class)
    public ResponseEntity<ProblemDetail> handleRateLimit(RateLimitExceededException ex) {
        ProblemDetail problem = createProblem(
                HttpStatus.TOO_MANY_REQUESTS,
                "https://resonantia.dev/errors/rate-limit-exceeded",
                "Too Many Requests",
                ex.getMessage()
        );
        problem.setProperty("scope", ex.getScope());
        problem.setProperty("limit", ex.getLimit());
        problem.setProperty("retryAfterSeconds", ex.getRetryAfterSeconds());

        HttpHeaders headers = new HttpHeaders();
        headers.setContentType(MediaType.APPLICATION_PROBLEM_JSON);
        headers.set("Retry-After", String.valueOf(ex.getRetryAfterSeconds()));
        headers.set("X-RateLimit-Limit", String.valueOf(ex.getLimit()));
        headers.set("X-RateLimit-Remaining", "0");
        headers.set("X-RateLimit-Reset", String.valueOf(ex.getResetEpochSeconds()));

        return ResponseEntity.status(HttpStatus.TOO_MANY_REQUESTS)
                .headers(headers)
                .body(problem);
    }

    @ExceptionHandler(ExternalMediaImportException.class)
    public ProblemDetail handleExternalMediaImport(ExternalMediaImportException ex) {
        ProblemDetail problem = createProblem(
                ex.getStatus(),
                "https://resonantia.dev/errors/external-media-import",
                "External Media Import Failed",
                ex.getMessage()
        );
        if (ex.getErrorCode() != null && !ex.getErrorCode().isBlank()) {
            problem.setProperty("errorCode", ex.getErrorCode());
        }
        return problem;
    }

    @ExceptionHandler(AdminUnauthorizedException.class)
    public ProblemDetail handleAdminUnauthorized(AdminUnauthorizedException ex) {
        ProblemDetail problem = createProblem(
                HttpStatus.UNAUTHORIZED,
                "https://resonantia.dev/errors/admin-unauthorized",
                "Admin Authentication Required",
                ex.getMessage()
        );
        problem.setProperty("errorCode", "ADMIN_UNAUTHORIZED");
        return problem;
    }

    @ExceptionHandler(TrackModerationException.class)
    public ProblemDetail handleTrackModeration(TrackModerationException ex) {
        ProblemDetail problem = createProblem(
                ex.getStatus(),
                "https://resonantia.dev/errors/track-moderation",
                "Track Moderation Restriction",
                ex.getMessage()
        );
        if (ex.getErrorCode() != null && !ex.getErrorCode().isBlank()) {
            problem.setProperty("errorCode", ex.getErrorCode());
        }
        return problem;
    }

    @ExceptionHandler(AudioSanitizationException.class)
    public ProblemDetail handleAudioSanitization(AudioSanitizationException ex) {
        ProblemDetail problem = createProblem(
                ex.getStatus(),
                "https://resonantia.dev/errors/audio-sanitization",
                "Audio Sanitization Failed",
                ex.getMessage()
        );
        if (ex.getErrorCode() != null && !ex.getErrorCode().isBlank()) {
            problem.setProperty("errorCode", ex.getErrorCode());
        }
        return problem;
    }

    @ExceptionHandler(QueuePublishException.class)
    public ProblemDetail handleQueueUnavailable(QueuePublishException ex) {
        log.error("Failed to enqueue audio analysis job", ex);
        return createProblem(
                HttpStatus.SERVICE_UNAVAILABLE,
                "https://resonantia.dev/errors/queue-unavailable",
                "Analysis Queue Unavailable",
                "Unable to enqueue audio analysis job at this time; please retry"
        );
    }

    @ExceptionHandler({AsyncRequestNotUsableException.class, AsyncRequestTimeoutException.class})
    public void handleAsyncStreamTermination(Exception ex) {
        log.debug("Async/SSE connection terminated: {}", ex.getMessage());
    }

    @ExceptionHandler(Exception.class)
    public ProblemDetail handleUnexpected(Exception ex) {
        log.error("Unhandled API exception", ex);
        return createProblem(
                HttpStatus.INTERNAL_SERVER_ERROR,
                "https://resonantia.dev/errors/internal",
                "Internal Server Error",
                "An unexpected internal error occurred"
        );
    }

    private ProblemDetail createProblem(HttpStatus status, String typeUri, String title, String detail) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(status, detail);
        problem.setType(URI.create(typeUri));
        problem.setTitle(title);
        problem.setProperty("timestamp", Instant.now());
        return problem;
    }
}
