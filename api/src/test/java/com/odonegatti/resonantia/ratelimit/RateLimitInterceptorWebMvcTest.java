package com.odonegatti.resonantia.ratelimit;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.config.WebMvcConfig;
import com.odonegatti.resonantia.controller.TrackController;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.service.AdminSessionService;
import com.odonegatti.resonantia.service.BeatmapQueryService;
import com.odonegatti.resonantia.service.TikTokTrackImportService;
import com.odonegatti.resonantia.service.TrackCatalogService;
import com.odonegatti.resonantia.service.TrackIngestionService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.mock.web.MockMultipartFile;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.multipart;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = TrackController.class)
@EnableConfigurationProperties(ResonantiaProperties.class)
@Import({WebMvcConfig.class, ClientIpResolver.class, GlobalExceptionHandler.class})
class RateLimitInterceptorWebMvcTest {

    private static final String SHA = "d".repeat(64);

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private RedisRateLimiter rateLimiter;

    @MockitoBean
    private TrackIngestionService trackIngestionService;

    @MockitoBean
    private BeatmapQueryService beatmapQueryService;

    @MockitoBean
    private TrackCatalogService trackCatalogService;

    @MockitoBean
    private TikTokTrackImportService tikTokTrackImportService;

    @MockitoBean
    private AdminSessionService adminSessionService;

    @Test
    void shouldAttachRateLimitHeadersOnAllowedPostAndRejectWith429WhenDenied() throws Exception {
        MockMultipartFile file = new MockMultipartFile("file", "song.wav", "audio/wav", "RIFF1234WAVE".getBytes());

        when(rateLimiter.check(RateLimitScope.UPLOAD, "198.51.100.7"))
                .thenReturn(
                        new RedisRateLimiter.RateLimitDecision(true, 5, 4, 0L, 1_796_500_060L),
                        new RedisRateLimiter.RateLimitDecision(false, 5, 0, 52L, 1_796_500_060L)
                );
        when(trackIngestionService.ingest(any(), any(), any(), eq(false), eq(TrackSourceType.COMMUNITY_UPLOAD), isNull()))
                .thenReturn(
                new TrackIngestionService.IngestResult(
                        new TrackUploadResponse(SHA, null, "COMPLETED", true, true, "song", "Artist", null, "/api/tracks/" + SHA + "/chart"),
                        true
                )
        );

        // Cliente tenta forjar X-Forwarded-For à esquerda (1.1.1.1), mas X-Real-IP do Nginx prevalece
        mockMvc.perform(multipart("/api/tracks")
                        .file(file)
                        .header("X-Forwarded-For", "1.1.1.1, 198.51.100.7")
                        .header("X-Real-IP", "198.51.100.7"))
                .andExpect(status().isOk())
                .andExpect(header().string("X-RateLimit-Limit", "5"))
                .andExpect(header().string("X-RateLimit-Remaining", "4"))
                .andExpect(header().string("X-RateLimit-Reset", "1796500060"));

        mockMvc.perform(multipart("/api/tracks")
                        .file(file)
                        .header("X-Forwarded-For", "2.2.2.2, 198.51.100.7")
                        .header("X-Real-IP", "198.51.100.7"))
                .andExpect(status().isTooManyRequests())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(header().string("Retry-After", "52"))
                .andExpect(header().string("X-RateLimit-Limit", "5"))
                .andExpect(header().string("X-RateLimit-Remaining", "0"))
                .andExpect(jsonPath("$.status").value(429))
                .andExpect(jsonPath("$.scope").value("uploads"));

        verify(rateLimiter, org.mockito.Mockito.times(2)).check(RateLimitScope.UPLOAD, "198.51.100.7");
    }

    @Test
    void shouldNeverRateLimitUnannotatedGetRoutesUnderApiTracks() throws Exception {
        when(beatmapQueryService.getChart(SHA, null, false))
                .thenReturn(new BeatmapQueryService.ChartLookupResult("{\"schema_version\":\"1.0\"}", "HIT"));

        mockMvc.perform(get("/api/tracks/{sha256}/chart", SHA))
                .andExpect(status().isOk())
                .andExpect(header().string("X-Cache", "HIT"));

        verifyNoInteractions(rateLimiter);
    }
}
