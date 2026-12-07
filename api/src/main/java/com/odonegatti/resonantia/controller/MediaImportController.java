package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.MediaImportResponse;
import com.odonegatti.resonantia.service.AdminSessionService;
import com.odonegatti.resonantia.service.TikTokTrackImportService;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.UUID;

@RestController
@RequestMapping("/api/imports")
public class MediaImportController {

    private final TikTokTrackImportService tikTokTrackImportService;
    private final AdminSessionService adminSessionService;

    public MediaImportController(
            TikTokTrackImportService tikTokTrackImportService,
            AdminSessionService adminSessionService
    ) {
        this.tikTokTrackImportService = tikTokTrackImportService;
        this.adminSessionService = adminSessionService;
    }

    @GetMapping(value = "/{importId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MediaImportResponse> getMediaImportStatus(
            @PathVariable UUID importId,
            HttpServletRequest request
    ) {
        boolean isAdmin = adminSessionService.isAdminRequest(request);
        return ResponseEntity.ok(tikTokTrackImportService.getImportStatus(importId, isAdmin));
    }
}
