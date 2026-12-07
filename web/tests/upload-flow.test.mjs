import { describe, it } from "node:test";
import assert from "node:assert/strict";

import { ApiError } from "../js/api-client.js";
import {
  deriveDefaultTitle,
  startTikTokImportFlow,
  startTrackUploadFlow,
} from "../js/upload-flow.js";

const SHA = "c50e1a17e1b21a500ab1db6277c0afe5081c1fd4e2a8001b36015e54b80a9610";

function makeAudioFile(name = "cathedral_boss.mp3", size = 4096) {
  return { name, size };
}

describe("upload-flow state machine", () => {
  it("derives clean default title from filename", () => {
    assert.equal(deriveDefaultTitle("dark_cathedral-boss_v2.mp3"), "dark cathedral boss v2");
    assert.equal(deriveDefaultTitle("C:\\music\\Seraph.OGG"), "Seraph");
    assert.equal(deriveDefaultTitle(""), "Untitled Track");
  });

  it("executes 200 OK SHA-256 CACHE HIT fast-path without opening SSE", async () => {
    const phases = [];
    let sseCalled = false;

    const fakeApi = {
      uploadTrack: async () => ({
        status: 200,
        cacheHit: true,
        deduplicated: true,
        readyImmediately: true,
        elapsedMs: 7,
        rateLimit: { limit: 5, remaining: 4 },
        data: {
          trackSha256: SHA,
          jobId: null,
          status: "COMPLETED",
          title: "Epic Boss Battle",
          artist: "SubspaceAudio",
        },
      }),
      subscribeJobStream: () => {
        sseCalled = true;
        return { close: () => {} };
      },
      getTrackChart: async () => ({
        rawJson: '{"schema_version":"1.0","bpm":174.4,"beats":[{"time_sec":0}]}',
        parsed: { schema_version: "1.0", bpm: 174.4, beats: [{ time_sec: 0 }] },
        cacheStatus: "HIT",
        elapsedMs: 3,
      }),
    };

    const flow = startTrackUploadFlow({
      apiClient: fakeApi,
      file: makeAudioFile("epic_boss.mp3"),
      onStateChange: (ev) => phases.push(ev.phase),
    });

    const result = await flow.promise;
    assert.equal(sseCalled, false);
    assert.deepEqual(phases, ["UPLOADING", "CACHE_HIT", "READY"]);
    assert.equal(result.cacheHit, true);
    assert.equal(result.chartCacheStatus, "HIT");
    assert.equal(result.uploadElapsedMs, 7);
  });

  it("executes 202 Accepted -> SSE QUEUED -> PROCESSING -> COMPLETED -> READY", async () => {
    const phases = [];

    const fakeApi = {
      uploadTrack: async () => ({
        status: 202,
        cacheHit: false,
        deduplicated: false,
        readyImmediately: false,
        elapsedMs: 18,
        rateLimit: { limit: 5, remaining: 3 },
        data: {
          trackSha256: SHA,
          jobId: "job-777",
          status: "QUEUED",
          title: "Custom Song",
          artist: "Author",
          streamUrl: "/api/jobs/job-777/stream",
        },
      }),
      subscribeJobStream: (_jobId, { onStatus }) => {
        queueMicrotask(() => {
          onStatus({ status: "QUEUED", jobId: "job-777" });
          onStatus({ status: "PROCESSING", jobId: "job-777", workerId: "worker-02", attemptCount: 1 });
          onStatus({
            status: "COMPLETED",
            jobId: "job-777",
            workerId: "worker-02",
            processingMs: 425,
          });
        });
        return { close: () => {} };
      },
      getTrackChart: async () => ({
        rawJson: '{"schema_version":"1.0","bpm":128,"beats":[{"time_sec":0}]}',
        parsed: { schema_version: "1.0", bpm: 128, beats: [{ time_sec: 0 }] },
        cacheStatus: "HIT",
        elapsedMs: 4,
      }),
    };

    const flow = startTrackUploadFlow({
      apiClient: fakeApi,
      file: makeAudioFile("custom.wav"),
      title: "Custom Song",
      artist: "Author",
      onStateChange: (ev) => phases.push(ev.phase),
    });

    const result = await flow.promise;
    assert.deepEqual(phases, ["UPLOADING", "QUEUED", "QUEUED", "PROCESSING", "READY"]);
    assert.equal(result.workerId, "worker-02");
    assert.equal(result.processingMs, 425);
  });

  it("maps 429 Too Many Requests with Retry-After and FAILED worker status cleanly", async () => {
    const errors = [];
    const limitedApi = {
      uploadTrack: async () => {
        throw new ApiError("Rate limit exceeded", { status: 429, retryAfterSec: 42 });
      },
    };

    const flow1 = startTrackUploadFlow({
      apiClient: limitedApi,
      file: makeAudioFile("track.mp3"),
      onStateChange: (ev) => {
        if (ev.phase === "ERROR") {
          errors.push(ev);
        }
      },
    });
    await assert.rejects(() => flow1.promise, (err) => err.status === 429);
    assert.equal(errors[0].retryAfterSec, 42);

    const failedEvents = [];
    const failedJobApi = {
      uploadTrack: async () => ({
        status: 202,
        readyImmediately: false,
        cacheHit: false,
        deduplicated: false,
        elapsedMs: 12,
        data: { trackSha256: SHA, jobId: "job-bad", status: "QUEUED", streamUrl: "/api/jobs/job-bad/stream" },
      }),
      subscribeJobStream: (_id, { onStatus }) => {
        queueMicrotask(() => {
          onStatus({
            status: "FAILED",
            jobId: "job-bad",
            errorCode: "AUDIO_DECODE_FAILED",
            errorMessage: "Arquivo de áudio corrompido.",
          });
        });
        return { close: () => {} };
      },
    };

    const flow2 = startTrackUploadFlow({
      apiClient: failedJobApi,
      file: makeAudioFile("corrupt.mp3"),
      onStateChange: (ev) => {
        if (ev.phase === "FAILED") {
          failedEvents.push(ev);
        }
      },
    });
    await assert.rejects(() => flow2.promise);
    assert.equal(failedEvents[0].errorCode, "AUDIO_DECODE_FAILED");
  });

  it("executes TikTok import flow (202 -> SSE -> READY with persisted audioUrl) and rejects invalid URLs", async () => {
    const phases = [];
    const fakeApi = {
      importTikTokTrack: async () => ({
        status: 202,
        cacheHit: false,
        deduplicated: false,
        readyImmediately: false,
        elapsedMs: 1420,
        data: {
          trackSha256: SHA,
          jobId: "job-tt-9",
          status: "QUEUED",
          title: "Cathedral Edit",
          artist: "DJ Vitral",
          streamUrl: "/api/jobs/job-tt-9/stream",
        },
      }),
      subscribeJobStream: (_jobId, { onStatus }) => {
        queueMicrotask(() => {
          onStatus({ status: "PROCESSING", jobId: "job-tt-9", workerId: "worker-01" });
          onStatus({ status: "COMPLETED", jobId: "job-tt-9", workerId: "worker-01", processingMs: 390 });
        });
        return { close: () => {} };
      },
      getTrackChart: async () => ({
        rawJson: '{"schema_version":"1.0","bpm":142,"beats":[{"time_sec":0}]}',
        parsed: { schema_version: "1.0", bpm: 142, beats: [{ time_sec: 0 }] },
        cacheStatus: "HIT",
        elapsedMs: 3,
      }),
      getTrackAudioUrl: (sha) => `/api/tracks/${sha}/audio`,
    };

    const flow = startTikTokImportFlow({
      apiClient: fakeApi,
      url: "https://vm.tiktok.com/ZM8abc123/",
      onStateChange: (ev) => phases.push(ev.phase),
    });

    const ready = await flow.promise;
    assert.deepEqual(phases, ["UPLOADING", "QUEUED", "PROCESSING", "READY"]);
    assert.equal(ready.audioUrl, `/api/tracks/${SHA}/audio`);
    assert.equal(ready.workerId, "worker-01");

    const badFlow = startTikTokImportFlow({
      apiClient: fakeApi,
      url: "https://youtube.com/watch?v=invalid",
    });
    await assert.rejects(() => badFlow.promise, (err) => err instanceof ApiError && err.status === 400);
  });

  it("polls async media import (202 FETCHING -> QUEUED -> SSE -> READY) and propagates pending chartAccessToken", async () => {
    const phases = [];
    let pollCalls = 0;
    const fakeAsyncApi = {
      importTikTokTrack: async () => ({
        status: 202,
        cacheHit: false,
        deduplicated: false,
        readyImmediately: false,
        elapsedMs: 12,
        data: {
          importId: "imp-long-1",
          status: "FETCHING",
          title: "Long Mixtape",
          artist: "Community",
        },
      }),
      getMediaImportStatus: async () => {
        pollCalls += 1;
        if (pollCalls === 1) {
          return { status: 200, data: { importId: "imp-long-1", status: "FETCHING" } };
        }
        return {
          status: 200,
          data: {
            importId: "imp-long-1",
            status: "QUEUED",
            trackSha256: SHA,
            jobId: "job-long-2",
            title: "Long Mixtape",
            artist: "Community",
            streamUrl: "/api/jobs/job-long-2/stream",
            moderationStatus: "PENDING_REVIEW",
            chartAccessToken: "hmac-token-abc",
          },
        };
      },
      subscribeJobStream: (_jobId, { onStatus }) => {
        queueMicrotask(() => {
          onStatus({ status: "PROCESSING", jobId: "job-long-2", workerId: "worker-04" });
          onStatus({ status: "COMPLETED", jobId: "job-long-2", workerId: "worker-04", processingMs: 810 });
        });
        return { close: () => {} };
      },
      getTrackChart: async (_sha, opts) => {
        assert.equal(opts?.accessToken, "hmac-token-abc");
        return {
          rawJson: '{"schema_version":"1.0","bpm":148,"beats":[{"time_sec":0}]}',
          parsed: { schema_version: "1.0", bpm: 148, beats: [{ time_sec: 0 }] },
          cacheStatus: "MISS",
          elapsedMs: 5,
        };
      },
    };

    const flow = startTikTokImportFlow({
      apiClient: fakeAsyncApi,
      url: "https://www.tiktok.com/@mixtape/video/734567890123",
      pollIntervalMs: 5,
      onStateChange: (ev) => phases.push(ev.phase),
    });

    const ready = await flow.promise;
    assert.deepEqual(phases, ["UPLOADING", "EXTRACTING", "QUEUED", "PROCESSING", "READY"]);
    assert.equal(pollCalls, 2);
    assert.equal(ready.moderationStatus, "PENDING_REVIEW");
    assert.equal(ready.chartAccessToken, "hmac-token-abc");
    assert.equal(ready.audioUrl, null);
  });
});
