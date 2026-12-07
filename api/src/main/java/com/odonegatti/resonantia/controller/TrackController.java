package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.ImportTikTokRequest;
import com.odonegatti.resonantia.dto.TrackCatalogPageResponse;
import com.odonegatti.resonantia.dto.TrackMetadataResponse;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.ratelimit.RateLimitScope;
import com.odonegatti.resonantia.ratelimit.RateLimited;
import com.odonegatti.resonantia.service.BeatmapQueryService;
import com.odonegatti.resonantia.service.TikTokTrackImportService;
import com.odonegatti.resonantia.service.TrackCatalogService;
import com.odonegatti.resonantia.service.TrackIngestionService;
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

    public TrackController(
            TrackIngestionService trackIngestionService,
            BeatmapQueryService beatmapQueryService,
            TrackCatalogService trackCatalogService,
            TikTokTrackImportService tikTokTrackImportService
    ) {
        this.trackIngestionService = trackIngestionService;
        this.beatmapQueryService = beatmapQueryService;
        this.trackCatalogService = trackCatalogService;
        this.tikTokTrackImportService = tikTokTrackImportService;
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
            @RequestParam(value = "artist", required = false) String artist
    ) {
        TrackIngestionService.IngestResult result = trackIngestionService.ingest(file, title, artist);
        return toUploadResponseEntity(result);
    }

    @RateLimited(RateLimitScope.UPLOAD)
    @PostMapping(
            value = "/import-tiktok",
            consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE
    )
    public ResponseEntity<TrackUploadResponse> importTikTokTrack(
            @Valid @RequestBody ImportTikTokRequest request
    ) {
        TrackIngestionService.IngestResult result = tikTokTrackImportService.importFromTikTokUrl(
                request.url(),
                request.title(),
                request.artist()
        );
        return toUploadResponseEntity(result);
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
    public ResponseEntity<TrackMetadataResponse> getTrackMetadata(@PathVariable String sha256) {
        return ResponseEntity.ok(beatmapQueryService.getTrackMetadata(sha256));
    }

    @GetMapping(value = "/{sha256}/chart", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<String> getTrackChart(@PathVariable String sha256) {
        BeatmapQueryService.ChartLookupResult result = beatmapQueryService.getChart(sha256);
        return ResponseEntity.ok()
                .contentType(MediaType.APPLICATION_JSON)
                .header("X-Cache", result.cacheStatus())
                .body(result.chartJson());
    }

    @GetMapping(value = "/{sha256}/audio")
    public ResponseEntity<Resource> streamTrackAudio(@PathVariable String sha256) {
        TrackCatalogService.AudioFileResult audio = trackCatalogService.loadTrackAudio(sha256);
        ContentDisposition disposition = ContentDisposition.inline()
                .filename(audio.filename())
                .build();
        return ResponseEntity.ok()
                .contentType(audio.mediaType())
                .contentLength(audio.contentLength())
                .cacheControl(CacheControl.maxAge(Duration.ofDays(365)).cachePublic().immutable())
                .header(HttpHeaders.CONTENT_DISPOSITION, disposition.toString())
                .body(new FileSystemResource(audio.path()));
    }
}
