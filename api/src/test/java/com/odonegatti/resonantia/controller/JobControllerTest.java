package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.JobStatusEventDto;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.service.JobStatusService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

import java.time.Instant;
import java.util.UUID;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.request;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = JobController.class)
@Import(GlobalExceptionHandler.class)
class JobControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private JobStatusService jobStatusService;

    @Test
    void shouldReturn200WithJobStatusJson() throws Exception {
        UUID jobId = UUID.fromString("55555555-5555-5555-5555-555555555555");
        JobStatusEventDto dto = new JobStatusEventDto(
                jobId, "a".repeat(64), AnalysisJobStatus.COMPLETED, "worker-1", 1, 240,
                null, null, Instant.parse("2026-12-05T21:45:00Z")
        );
        when(jobStatusService.getJobStatus(jobId)).thenReturn(dto);

        mockMvc.perform(get("/api/jobs/{jobId}", jobId))
                .andExpect(status().isOk())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.jobId").value(jobId.toString()))
                .andExpect(jsonPath("$.status").value("COMPLETED"))
                .andExpect(jsonPath("$.processingMs").value(240));
    }

    @Test
    void shouldReturn404And400ForUnknownOrInvalidJobId() throws Exception {
        UUID missingId = UUID.randomUUID();
        when(jobStatusService.getJobStatus(missingId))
                .thenThrow(new ResourceNotFoundException("AnalysisJob", missingId.toString()));

        mockMvc.perform(get("/api/jobs/{jobId}", missingId))
                .andExpect(status().isNotFound())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));

        mockMvc.perform(get("/api/jobs/not-a-uuid"))
                .andExpect(status().isBadRequest())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));
    }

    @Test
    void shouldReturnSseStreamWithAntiBufferingHeaders() throws Exception {
        UUID jobId = UUID.fromString("66666666-6666-6666-6666-666666666666");
        SseEmitter emitter = new SseEmitter(10_000L);
        emitter.complete();
        when(jobStatusService.streamJobStatus(jobId)).thenReturn(emitter);

        mockMvc.perform(get("/api/jobs/{jobId}/stream", jobId))
                .andExpect(request().asyncStarted())
                .andExpect(header().string("Cache-Control", "no-cache"))
                .andExpect(header().string("X-Accel-Buffering", "no"));
    }
}
