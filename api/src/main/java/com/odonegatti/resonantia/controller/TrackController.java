package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.TrackMetadataResponse;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.ratelimit.RateLimitScope;
import com.odonegatti.resonantia.ratelimit.RateLimited;
import com.odonegatti.resonantia.service.BeatmapQueryService;
import com.odonegatti.resonantia.service.TrackIngestionService;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RequestPart;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.multipart.MultipartFile;

import java.net.URI;

@RestController
@RequestMapping("/api/tracks")
public class TrackController {

    private final TrackIngestionService trackIngestionService;
    private final BeatmapQueryService beatmapQueryService;

    public TrackController(
            TrackIngestionService trackIngestionService,
            BeatmapQueryService beatmapQueryService
    ) {
        this.trackIngestionService = trackIngestionService;
        this.beatmapQueryService = beatmapQueryService;
    }

    @RateLimited(RateLimitScope.UPLOAD)
    @PostMapping(consumes = MediaType.MULTIPART_FORM_DATA_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TrackUploadResponse> uploadTrack(
            @RequestPart("file") MultipartFile file,
            @RequestParam(value = "title", required = false) String title,
            @RequestParam(value = "artist", required = false) String artist
    ) {
        TrackIngestionService.IngestResult result = trackIngestionService.ingest(file, title, artist);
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
}
