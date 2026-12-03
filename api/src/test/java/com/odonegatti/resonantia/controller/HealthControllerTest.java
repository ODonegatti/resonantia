package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.DependencyHealth;
import com.odonegatti.resonantia.dto.HealthStatusResponse;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.service.HealthCheckService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.time.Instant;
import java.util.Map;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = HealthController.class)
@Import(GlobalExceptionHandler.class)
class HealthControllerTest {

    private static final Instant FIXED_NOW = Instant.parse("2026-12-03T20:00:00Z");

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private HealthCheckService healthCheckService;

    @Test
    void shouldReturn200WhenAllDependenciesAreUp() throws Exception {
        HealthStatusResponse healthy = new HealthStatusResponse(
                DependencyHealth.UP,
                "resonantia-api",
                FIXED_NOW,
                Map.of(
                        "postgres", DependencyHealth.up(3, "PostgreSQL reachable"),
                        "redis", DependencyHealth.up(1, "PONG")
                )
        );
        when(healthCheckService.checkHealth()).thenReturn(healthy);

        mockMvc.perform(get("/api/health"))
                .andExpect(status().isOk())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.status").value("UP"))
                .andExpect(jsonPath("$.service").value("resonantia-api"))
                .andExpect(jsonPath("$.up").doesNotExist())
                .andExpect(jsonPath("$.dependencies.postgres.status").value("UP"))
                .andExpect(jsonPath("$.dependencies.postgres.up").doesNotExist())
                .andExpect(jsonPath("$.dependencies.redis.status").value("UP"))
                .andExpect(jsonPath("$.dependencies.redis.up").doesNotExist());
    }

    @Test
    void shouldReturn503WhenAnyDependencyIsDown() throws Exception {
        HealthStatusResponse degraded = new HealthStatusResponse(
                DependencyHealth.DOWN,
                "resonantia-api",
                FIXED_NOW,
                Map.of(
                        "postgres", DependencyHealth.up(2, "PostgreSQL reachable"),
                        "redis", DependencyHealth.down(15, "Redis unreachable")
                )
        );
        when(healthCheckService.checkHealth()).thenReturn(degraded);

        mockMvc.perform(get("/api/health"))
                .andExpect(status().isServiceUnavailable())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.status").value("DOWN"))
                .andExpect(jsonPath("$.dependencies.postgres.status").value("UP"))
                .andExpect(jsonPath("$.dependencies.redis.status").value("DOWN"))
                .andExpect(jsonPath("$.dependencies.redis.detail").value("Redis unreachable"));
    }

    @Test
    void shouldReturnProblemDetailWhenUnexpectedErrorOccurs() throws Exception {
        when(healthCheckService.checkHealth()).thenThrow(new RuntimeException("boom"));

        mockMvc.perform(get("/api/health"))
                .andExpect(status().isInternalServerError())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Internal Server Error"))
                .andExpect(jsonPath("$.status").value(500))
                .andExpect(jsonPath("$.detail").value("An unexpected internal error occurred"));
    }
}
