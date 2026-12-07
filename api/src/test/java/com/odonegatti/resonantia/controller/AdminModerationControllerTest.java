package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.AdminTrackModerationDto;
import com.odonegatti.resonantia.dto.AdminTrackModerationPageResponse;
import com.odonegatti.resonantia.exception.AdminUnauthorizedException;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.service.AdminModerationService;
import com.odonegatti.resonantia.service.AdminSessionService;
import com.odonegatti.resonantia.service.BeatmapQueryService;
import com.odonegatti.resonantia.service.TrackCatalogService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.List;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = AdminModerationController.class)
@Import(GlobalExceptionHandler.class)
class AdminModerationControllerTest {

    private static final String SHA = "e".repeat(64);

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private AdminSessionService adminSessionService;

    @MockitoBean
    private AdminModerationService adminModerationService;

    @MockitoBean
    private BeatmapQueryService beatmapQueryService;

    @Test
    void shouldRejectUnauthenticatedRequestsWith401() throws Exception {
        when(adminSessionService.requireAdmin(any()))
                .thenThrow(new AdminUnauthorizedException("Autenticação de administrador necessária."));

        mockMvc.perform(get("/api/admin/tracks"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.status").value(401));
    }

    @Test
    void shouldListPreviewApproveAndRejectTracksWhenAuthenticated(@TempDir Path tempDir) throws Exception {
        when(adminSessionService.requireAdmin(any()))
                .thenReturn(new AdminSessionService.AdminSession("admin"));

        AdminTrackModerationDto pendingDto = new AdminTrackModerationDto(
                SHA, "Community Beat", "User1", TrackSourceType.COMMUNITY_TIKTOK,
                "https://www.tiktok.com/@user/video/123", ModerationStatus.PENDING_REVIEW,
                185.0, new BigDecimal("128.00"), true, 2_400_000L,
                Instant.parse("2026-12-06T22:00:00Z"), null, null
        );
        when(adminModerationService.listTracks(ModerationStatus.PENDING_REVIEW, 0, 20))
                .thenReturn(new AdminTrackModerationPageResponse(0, 20, 1, 1, List.of(pendingDto)));

        mockMvc.perform(get("/api/admin/tracks").param("status", "PENDING_REVIEW"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.items[0].trackSha256").value(SHA))
                .andExpect(jsonPath("$.items[0].moderationStatus").value("PENDING_REVIEW"));

        Path audioFile = tempDir.resolve("safe.mp3");
        Files.write(audioFile, "ID3audio".getBytes());
        when(adminModerationService.loadAdminTrackAudio(SHA))
                .thenReturn(new TrackCatalogService.AudioFileResult(
                        audioFile, MediaType.parseMediaType("audio/mpeg"), 8L, "track_" + SHA.substring(0, 12) + ".mp3"
                ));

        mockMvc.perform(get("/api/admin/tracks/{sha256}/audio", SHA))
                .andExpect(status().isOk())
                .andExpect(header().string("X-Content-Type-Options", "nosniff"))
                .andExpect(header().string("Content-Security-Policy", "default-src 'none'; sandbox"));

        AdminTrackModerationDto approvedDto = new AdminTrackModerationDto(
                SHA, "Community Beat", "User1", TrackSourceType.COMMUNITY_TIKTOK,
                "https://www.tiktok.com/@user/video/123", ModerationStatus.APPROVED,
                185.0, new BigDecimal("128.00"), true, 2_400_000L,
                Instant.parse("2026-12-06T22:00:00Z"), Instant.parse("2026-12-06T22:05:00Z"), null
        );
        when(adminModerationService.approveTrack(SHA)).thenReturn(approvedDto);

        mockMvc.perform(post("/api/admin/tracks/{sha256}/approve", SHA))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.moderationStatus").value("APPROVED"));

        AdminTrackModerationDto rejectedDto = new AdminTrackModerationDto(
                SHA, "Community Beat", "User1", TrackSourceType.COMMUNITY_TIKTOK,
                "https://www.tiktok.com/@user/video/123", ModerationStatus.REJECTED,
                185.0, new BigDecimal("128.00"), false, 2_400_000L,
                Instant.parse("2026-12-06T22:00:00Z"), Instant.parse("2026-12-06T22:06:00Z"), "Copyright claim"
        );
        when(adminModerationService.rejectTrack(eq(SHA), eq("Copyright claim"), eq(true))).thenReturn(rejectedDto);

        mockMvc.perform(post("/api/admin/tracks/{sha256}/reject", SHA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"reason":"Copyright claim","blockHash":true}
                                """))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.moderationStatus").value("REJECTED"));
    }
}
