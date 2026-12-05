package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.LeaderboardPageResponse;
import com.odonegatti.resonantia.dto.SubmitRunRequest;
import com.odonegatti.resonantia.dto.SubmitRunResponse;
import com.odonegatti.resonantia.ratelimit.RateLimitScope;
import com.odonegatti.resonantia.ratelimit.RateLimited;
import com.odonegatti.resonantia.service.LeaderboardService;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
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
@RequestMapping("/api/tracks/{sha256}")
public class LeaderboardController {

    private final LeaderboardService leaderboardService;

    public LeaderboardController(LeaderboardService leaderboardService) {
        this.leaderboardService = leaderboardService;
    }

    @RateLimited(RateLimitScope.RUN)
    @PostMapping(
            value = "/runs",
            consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE
    )
    public ResponseEntity<SubmitRunResponse> submitRun(
            @PathVariable String sha256,
            @Valid @RequestBody SubmitRunRequest request
    ) {
        SubmitRunResponse response = leaderboardService.submitRun(sha256, request);
        return ResponseEntity.status(HttpStatus.CREATED).body(response);
    }

    @GetMapping(value = "/leaderboard", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LeaderboardPageResponse> getLeaderboard(
            @PathVariable String sha256,
            @RequestParam(value = "page", defaultValue = "0") int page,
            @RequestParam(value = "size", required = false) Integer size
    ) {
        LeaderboardService.LeaderboardQueryResult result = leaderboardService.getLeaderboard(sha256, page, size);
        return ResponseEntity.ok()
                .header("X-Cache", result.cacheStatus())
                .body(result.response());
    }
}
