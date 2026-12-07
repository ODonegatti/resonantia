package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.AdminRejectRequest;
import com.odonegatti.resonantia.dto.AdminTrackModerationDto;
import com.odonegatti.resonantia.dto.AdminTrackModerationPageResponse;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.service.AdminModerationService;
import com.odonegatti.resonantia.service.AdminSessionService;
import com.odonegatti.resonantia.service.BeatmapQueryService;
import com.odonegatti.resonantia.service.TrackCatalogService;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import org.springframework.core.io.FileSystemResource;
import org.springframework.core.io.Resource;
import org.springframework.http.CacheControl;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/admin/tracks")
public class AdminModerationController {

    private final AdminSessionService adminSessionService;
    private final AdminModerationService adminModerationService;
    private final BeatmapQueryService beatmapQueryService;

    public AdminModerationController(
            AdminSessionService adminSessionService,
            AdminModerationService adminModerationService,
            BeatmapQueryService beatmapQueryService
    ) {
        this.adminSessionService = adminSessionService;
        this.adminModerationService = adminModerationService;
        this.beatmapQueryService = beatmapQueryService;
    }

    @GetMapping(produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTrackModerationPageResponse> listModerationTracks(
            @RequestParam(value = "status", defaultValue = "PENDING_REVIEW") ModerationStatus status,
            @RequestParam(value = "page", defaultValue = "0") int page,
            @RequestParam(value = "size", defaultValue = "20") int size,
            HttpServletRequest request
    ) {
        adminSessionService.requireAdmin(request);
        return ResponseEntity.ok(adminModerationService.listTracks(status, page, size));
    }

    @GetMapping(value = "/{sha256}/audio")
    public ResponseEntity<Resource> streamAdminTrackAudio(
            @PathVariable String sha256,
            HttpServletRequest request
    ) {
        adminSessionService.requireAdmin(request);
        TrackCatalogService.AudioFileResult audio = adminModerationService.loadAdminTrackAudio(sha256);
        String ext = inferExtension(audio.mediaType());
        ContentDisposition disposition = ContentDisposition.inline()
                .filename("review_" + sha256.substring(0, Math.min(12, sha256.length())) + ext)
                .build();
        return ResponseEntity.ok()
                .contentType(audio.mediaType())
                .contentLength(audio.contentLength())
                .cacheControl(CacheControl.noStore())
                .header(HttpHeaders.CONTENT_DISPOSITION, disposition.toString())
                .header("X-Content-Type-Options", "nosniff")
                .header("Content-Security-Policy", "default-src 'none'; sandbox")
                .header("Cross-Origin-Resource-Policy", "same-origin")
                .body(new FileSystemResource(audio.path()));
    }

    @GetMapping(value = "/{sha256}/chart", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<String> getAdminTrackChart(
            @PathVariable String sha256,
            HttpServletRequest request
    ) {
        adminSessionService.requireAdmin(request);
        BeatmapQueryService.ChartLookupResult result = beatmapQueryService.getChart(sha256, null, true);
        return ResponseEntity.ok()
                .contentType(MediaType.APPLICATION_JSON)
                .header("X-Cache", result.cacheStatus())
                .body(result.chartJson());
    }

    @PostMapping(value = "/{sha256}/approve", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTrackModerationDto> approveTrack(
            @PathVariable String sha256,
            HttpServletRequest request
    ) {
        adminSessionService.requireAdmin(request);
        return ResponseEntity.ok(adminModerationService.approveTrack(sha256));
    }

    @PostMapping(value = "/{sha256}/reject", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<AdminTrackModerationDto> rejectTrack(
            @PathVariable String sha256,
            @Valid @RequestBody(required = false) AdminRejectRequest body,
            HttpServletRequest request
    ) {
        adminSessionService.requireAdmin(request);
        String reason = body != null ? body.reason() : null;
        boolean blockHash = body == null || body.blockHash() == null || body.blockHash();
        return ResponseEntity.ok(adminModerationService.rejectTrack(sha256, reason, blockHash));
    }

    private static String inferExtension(MediaType mediaType) {
        if (mediaType != null) {
            if ("wav".equalsIgnoreCase(mediaType.getSubtype()) || "x-wav".equalsIgnoreCase(mediaType.getSubtype())) {
                return ".wav";
            }
            if ("ogg".equalsIgnoreCase(mediaType.getSubtype())) {
                return ".ogg";
            }
        }
        return ".mp3";
    }
}
