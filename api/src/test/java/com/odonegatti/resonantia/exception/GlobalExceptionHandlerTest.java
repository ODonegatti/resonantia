package com.odonegatti.resonantia.exception;

import com.odonegatti.resonantia.model.AnalysisJobStatus;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.context.request.async.AsyncRequestNotUsableException;
import org.springframework.web.multipart.MaxUploadSizeExceededException;

import java.util.UUID;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = GlobalExceptionHandlerTest.ErrorProbeController.class)
@Import({GlobalExceptionHandler.class, GlobalExceptionHandlerTest.ErrorProbeController.class})
class GlobalExceptionHandlerTest {

    @Autowired
    private MockMvc mockMvc;

    @Test
    void shouldReturn404ProblemDetailForResourceNotFound() throws Exception {
        mockMvc.perform(get("/test-errors/not-found"))
                .andExpect(status().isNotFound())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Resource Not Found"))
                .andExpect(jsonPath("$.resourceType").value("Track"))
                .andExpect(jsonPath("$.resourceId").value("abc"));
    }

    @Test
    void shouldReturn409ProblemDetailWithJobMetadataForAnalysisConflict() throws Exception {
        mockMvc.perform(get("/test-errors/conflict"))
                .andExpect(status().isConflict())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Analysis Not Ready"))
                .andExpect(jsonPath("$.status").value(409))
                .andExpect(jsonPath("$.jobStatus").value("PROCESSING"))
                .andExpect(jsonPath("$.trackSha256").value("a".repeat(64)))
                .andExpect(jsonPath("$.streamUrl").value("/api/jobs/00000000-0000-0000-0000-000000000001/stream"));
    }

    @Test
    void shouldReturn413And415ProblemDetailsForUploadErrors() throws Exception {
        mockMvc.perform(get("/test-errors/too-large"))
                .andExpect(status().isPayloadTooLarge())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Payload Too Large"));

        mockMvc.perform(get("/test-errors/unsupported-media"))
                .andExpect(status().isUnsupportedMediaType())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Unsupported Audio Format"));
    }

    @Test
    void shouldReturn429WithRateLimitHeadersAndRetryAfter() throws Exception {
        mockMvc.perform(get("/test-errors/rate-limit"))
                .andExpect(status().isTooManyRequests())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(header().string("Retry-After", "42"))
                .andExpect(header().string("X-RateLimit-Limit", "5"))
                .andExpect(header().string("X-RateLimit-Remaining", "0"))
                .andExpect(header().string("X-RateLimit-Reset", "1796500000"))
                .andExpect(jsonPath("$.title").value("Too Many Requests"))
                .andExpect(jsonPath("$.scope").value("uploads"));
    }

    @Test
    void shouldReturn503ForQueueUnavailableAnd400ForValidation() throws Exception {
        mockMvc.perform(get("/test-errors/queue-down"))
                .andExpect(status().isServiceUnavailable())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Analysis Queue Unavailable"));

        mockMvc.perform(post("/test-errors/validate")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"\"}"))
                .andExpect(status().isBadRequest())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Validation Error"));
    }

    @Test
    void shouldIgnoreBrokenPipeAsyncNotUsableExceptionGracefully() throws Exception {
        mockMvc.perform(get("/test-errors/sse-broken"))
                .andExpect(status().isOk())
                .andExpect(content().string(""));
    }

    @Test
    void shouldReturn422ProblemDetailWithErrorCodeForAudioSanitizationFailure() throws Exception {
        mockMvc.perform(get("/test-errors/cdr-rejected"))
                .andExpect(status().isUnprocessableEntity())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Audio Sanitization Failed"))
                .andExpect(jsonPath("$.errorCode").value("FORBIDDEN_VIDEO_STREAM"));
    }

    @RestController
    @RequestMapping("/test-errors")
    static class ErrorProbeController {

        record Payload(@NotBlank String name) {
        }

        @GetMapping("/not-found")
        void notFound() {
            throw new ResourceNotFoundException("Track", "abc");
        }

        @GetMapping("/conflict")
        void conflict() {
            UUID jobId = UUID.fromString("00000000-0000-0000-0000-000000000001");
            throw new AnalysisConflictException(
                    "Beatmap is still being generated",
                    jobId,
                    "a".repeat(64),
                    AnalysisJobStatus.PROCESSING,
                    "/api/jobs/" + jobId + "/stream"
            );
        }

        @GetMapping("/too-large")
        void tooLarge() {
            throw new MaxUploadSizeExceededException(20L * 1024L * 1024L);
        }

        @GetMapping("/unsupported-media")
        void unsupportedMedia() {
            throw new UnsupportedAudioMediaException("Not valid MP3/WAV/OGG");
        }

        @GetMapping("/rate-limit")
        void rateLimit() {
            throw new RateLimitExceededException("uploads", 5, 42, 1796500000L);
        }

        @GetMapping("/queue-down")
        void queueDown() {
            throw new QueuePublishException("Redis stream unreachable", new RuntimeException("down"));
        }

        @GetMapping("/sse-broken")
        void sseBroken() throws AsyncRequestNotUsableException {
            throw new AsyncRequestNotUsableException("Client disconnected");
        }

        @GetMapping("/cdr-rejected")
        void cdrRejected() {
            throw new AudioSanitizationException(
                    HttpStatus.UNPROCESSABLE_ENTITY,
                    "FORBIDDEN_VIDEO_STREAM",
                    "Embedded video stream rejected"
            );
        }

        @PostMapping("/validate")
        void validate(@Valid @RequestBody Payload payload) {
        }
    }
}
