package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.ImportTikTokRequest;
import com.odonegatti.resonantia.dto.MediaImportResponse;
import com.odonegatti.resonantia.dto.TrackCatalogPageResponse;
import com.odonegatti.resonantia.dto.TrackMetadataResponse;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.ratelimit.RateLimitScope;
import com.odonegatti.resonantia.ratelimit.RateLimited;
import com.odonegatti.resonantia.service.AdminSessionService;
import com.odonegatti.resonantia.service.BeatmapQueryService;
import com.odonegatti.resonantia.service.TikTokTrackImportService;
import com.odonegatti.resonantia.service.TrackCatalogService;
import com.odonegatti.resonantia.service.TrackIngestionService;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import org.springframework.core.io.FileSystemResource;
import org.springframework.core.io.Resource;
import org.springframework.http.CacheControl;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RequestPart;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.multipart.MultipartFile;

import java.net.URI;
import java.time.Duration;

@RestController
@RequestMapping("/api/tracks")
public class TrackController {

    private final TrackIngestionService trackIngestionService;
    private final BeatmapQueryService beatmapQueryService;
    private final TrackCatalogService trackCatalogService;
    private final TikTokTrackImportService tikTokTrackImportService;
    private final AdminSessionService adminSessionService;

    public TrackController(
            TrackIngestionService trackIngestionService,
            BeatmapQueryService beatmapQueryService,
            TrackCatalogService trackCatalogService,
            TikTokTrackImportService tikTokTrackImportService,
            AdminSessionService adminSessionService
    ) {
        this.trackIngestionService = trackIngestionService;
        this.beatmapQueryService = beatmapQueryService;
        this.trackCatalogService = trackCatalogService;
        this.tikTokTrackImportService = tikTokTrackImportService;
        this.adminSessionService = adminSessionService;
    }

    @GetMapping(produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TrackCatalogPageResponse> listCatalogTracks(
            @RequestParam(value = "q", required = false) String query,
            @RequestParam(value = "page", defaultValue = "0") int page,
            @RequestParam(value = "size", defaultValue = "20") int size
    ) {
        return ResponseEntity.ok(trackCatalogService.searchCatalog(query, page, size));
    }

    @RateLimited(RateLimitScope.UPLOAD)
    @PostMapping(consumes = MediaType.MULTIPART_FORM_DATA_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TrackUploadResponse> uploadTrack(
            @RequestPart("file") MultipartFile file,
            @RequestParam(value = "title", required = false) String title,
            @RequestParam(value = "artist", required = false) String artist,
            HttpServletRequest request
    ) {
        boolean isAdmin = adminSessionService.isAdminRequest(request);
        TrackSourceType sourceType = isAdmin ? TrackSourceType.ADMIN_UPLOAD : TrackSourceType.COMMUNITY_UPLOAD;
        TrackIngestionService.IngestResult result =
                trackIngestionService.ingest(file, title, artist, isAdmin, sourceType, null);
        return toUploadResponseEntity(result);
    }

    @RateLimited(RateLimitScope.UPLOAD)
    @PostMapping(
            value = "/import-tiktok",
            consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE
    )
    public ResponseEntity<MediaImportResponse> importTikTokTrack(
            @Valid @RequestBody ImportTikTokRequest request,
            HttpServletRequest httpRequest
    ) {
        boolean isAdmin = adminSessionService.isAdminRequest(httpRequest);
        MediaImportResponse response = tikTokTrackImportService.startAsyncTikTokImport(
                request.url(),
                request.title(),
                request.artist(),
                isAdmin
        );
        ResponseEntity.BodyBuilder builder = ResponseEntity.status(HttpStatus.ACCEPTED);
        if (response.importId() != null) {
            builder.location(URI.create("/api/imports/" + response.importId()));
        }
        return builder.body(response);
    }

    private ResponseEntity<TrackUploadResponse> toUploadResponseEntity(TrackIngestionService.IngestResult result) {
        TrackUploadResponse body = result.response();
        if (result.readyImmediately()) {
            return ResponseEntity.ok(body);
        }

        ResponseEntity.BodyBuilder builder = ResponseEntity.status(HttpStatus.ACCEPTED);
        if (body.jobId() != null) {
            builder.location(URI.create("/api/jobs/" + body.jobId()));
        }
        return builder.body(body);
    }

    @GetMapping(value = "/{sha256}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TrackMetadataResponse> getTrackMetadata(
            @PathVariable String sha256,
            HttpServletRequest request
    ) {
        boolean isAdmin = adminSessionService.isAdminRequest(request);
        return ResponseEntity.ok(beatmapQueryService.getTrackMetadata(sha256, isAdmin));
    }

    @GetMapping(value = "/{sha256}/chart", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<String> getTrackChart(
            @PathVariable String sha256,
            @RequestParam(value = "accessToken", required = false) String accessToken,
            HttpServletRequest request
    ) {
        boolean isAdmin = adminSessionService.isAdminRequest(request);
        BeatmapQueryService.ChartLookupResult result = beatmapQueryService.getChart(sha256, accessToken, isAdmin);
        return ResponseEntity.ok()
                .contentType(MediaType.APPLICATION_JSON)
                .header("X-Cache", result.cacheStatus())
                .body(result.chartJson());
    }

    @GetMapping(value = "/{sha256}/audio")
    public ResponseEntity<Resource> streamTrackAudio(@PathVariable String sha256) {
        TrackCatalogService.AudioFileResult audio = trackCatalogService.loadTrackAudio(sha256);
        String ext = inferExtension(audio.mediaType());
        ContentDisposition disposition = ContentDisposition.inline()
                .filename("track_" + sha256.substring(0, Math.min(12, sha256.length())) + ext)
                .build();
        return ResponseEntity.ok()
                .contentType(audio.mediaType())
                .contentLength(audio.contentLength())
                .cacheControl(CacheControl.maxAge(Duration.ofDays(365)).cachePublic().immutable())
                .header(HttpHeaders.CONTENT_DISPOSITION, disposition.toString())
                .header("X-Content-Type-Options", "nosniff")
                .header("Content-Security-Policy", "default-src 'none'; sandbox")
                .header("Cross-Origin-Resource-Policy", "same-origin")
                .body(new FileSystemResource(audio.path()));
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
