package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.config.WebMvcConfig;
import com.odonegatti.resonantia.dto.MediaImportResponse;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.ratelimit.ClientIpResolver;
import com.odonegatti.resonantia.ratelimit.RedisRateLimiter;
import com.odonegatti.resonantia.service.AdminSessionService;
import com.odonegatti.resonantia.service.TikTokTrackImportService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.time.Instant;
import java.util.UUID;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = MediaImportController.class)
@EnableConfigurationProperties(ResonantiaProperties.class)
@Import({WebMvcConfig.class, ClientIpResolver.class, GlobalExceptionHandler.class})
class MediaImportControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private TikTokTrackImportService tikTokTrackImportService;

    @MockitoBean
    private AdminSessionService adminSessionService;

    @MockitoBean
    private RedisRateLimiter redisRateLimiter;

    @Test
    void shouldReturnImportStatusAnd404WhenUnknown() throws Exception {
        UUID importId = UUID.fromString("11111111-2222-3333-4444-555555555555");
        UUID jobId = UUID.fromString("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee");
        String sha = "e".repeat(64);
        when(tikTokTrackImportService.getImportStatus(importId, false)).thenReturn(new MediaImportResponse(
                importId, "QUEUED", "TIKTOK", sha, jobId, "QUEUED",
                "Cathedral Long Set", "DJ Vitral",
                "/api/jobs/" + jobId + "/stream", "/api/tracks/" + sha + "/chart",
                "/api/imports/" + importId, "PENDING_REVIEW", "token-123",
                null, null, Instant.parse("2026-12-06T23:00:00Z")
        ));

        mockMvc.perform(get("/api/imports/{importId}", importId))
                .andExpect(status().isOk())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.status").value("QUEUED"))
                .andExpect(jsonPath("$.jobId").value(jobId.toString()))
                .andExpect(jsonPath("$.chartAccessToken").value("token-123"));

        UUID missingId = UUID.fromString("99999999-9999-9999-9999-999999999999");
        when(tikTokTrackImportService.getImportStatus(missingId, false))
                .thenThrow(new ResourceNotFoundException("MediaImport", missingId.toString()));

        mockMvc.perform(get("/api/imports/{importId}", missingId))
                .andExpect(status().isNotFound())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));
    }
}
