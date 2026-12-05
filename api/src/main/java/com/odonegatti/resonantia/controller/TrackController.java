package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.service.TrackIngestionService;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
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

    public TrackController(TrackIngestionService trackIngestionService) {
        this.trackIngestionService = trackIngestionService;
    }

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
}
