package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.LeaderboardEntryDto;
import com.odonegatti.resonantia.dto.LeaderboardPageResponse;
import com.odonegatti.resonantia.dto.SubmitRunResponse;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.service.LeaderboardService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = LeaderboardController.class)
@Import(GlobalExceptionHandler.class)
class LeaderboardControllerTest {

    private static final String SHA = "c".repeat(64);

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private LeaderboardService leaderboardService;

    @Test
    void shouldReturn201CreatedForValidRunSubmission() throws Exception {
        UUID runId = UUID.fromString("88888888-8888-8888-8888-888888888888");
        when(leaderboardService.submitRun(eq(SHA), any())).thenReturn(new SubmitRunResponse(
                runId, SHA, "ODonegatti", 94_200, 94_200, 1L, true, Instant.parse("2026-12-05T22:10:00Z")
        ));

        String body = """
                {
                  "playerTag": "ODonegatti",
                  "score": 94200,
                  "accuracy": 98.75,
                  "maxCombo": 150,
                  "perfectCount": 140,
                  "greatCount": 8,
                  "offBeatCount": 2,
                  "telemetryJson": {"audioOffsetMs": -12}
                }
                """;

        mockMvc.perform(post("/api/tracks/{sha256}/runs", SHA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.runId").value(runId.toString()))
                .andExpect(jsonPath("$.rank").value(1))
                .andExpect(jsonPath("$.personalBest").value(true));
    }

    @Test
    void shouldRejectInvalidPlayerTagAndNonObjectTelemetryJsonWith400() throws Exception {
        String badTag = """
                {
                  "playerTag": "invalid tag!",
                  "score": 100,
                  "accuracy": 95.00,
                  "maxCombo": 10,
                  "perfectCount": 10,
                  "greatCount": 0,
                  "offBeatCount": 0
                }
                """;
        mockMvc.perform(post("/api/tracks/{sha256}/runs", SHA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(badTag))
                .andExpect(status().isBadRequest())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));

        String arrayTelemetry = """
                {
                  "playerTag": "Knight",
                  "score": 100,
                  "accuracy": 95.00,
                  "maxCombo": 10,
                  "perfectCount": 10,
                  "greatCount": 0,
                  "offBeatCount": 0,
                  "telemetryJson": [1, 2, 3]
                }
                """;
        mockMvc.perform(post("/api/tracks/{sha256}/runs", SHA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(arrayTelemetry))
                .andExpect(status().isBadRequest())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));
    }

    @Test
    void shouldReturnPaginatedLeaderboardWithXCacheHeader() throws Exception {
        UUID runId = UUID.randomUUID();
        LeaderboardPageResponse page = new LeaderboardPageResponse(
                SHA, 0, 20, 1L, 1,
                List.of(new LeaderboardEntryDto(
                        1L, "ODonegatti", 94_200, new BigDecimal("98.75"), 150, runId,
                        Instant.parse("2026-12-05T22:10:00Z")
                ))
        );
        when(leaderboardService.getLeaderboard(SHA, 0, 20))
                .thenReturn(new LeaderboardService.LeaderboardQueryResult(page, "HIT"));

        mockMvc.perform(get("/api/tracks/{sha256}/leaderboard", SHA)
                        .param("page", "0")
                        .param("size", "20"))
                .andExpect(status().isOk())
                .andExpect(header().string("X-Cache", "HIT"))
                .andExpect(jsonPath("$.totalPlayers").value(1))
                .andExpect(jsonPath("$.entries[0].rank").value(1))
                .andExpect(jsonPath("$.entries[0].playerTag").value("ODonegatti"));
    }
}
