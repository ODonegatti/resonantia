import { describe, it } from "node:test";
import assert from "node:assert/strict";

import {
  ApiError,
  MAX_UPLOAD_SIZE_BYTES,
  createApiClient,
  normalizeSha256,
  validatePlayerTag,
  validateUploadFile,
} from "../js/api-client.js";

const VALID_SHA = "5f33bce7a6188b2b2bda222ae3dca0a74e28204ca0fa44866cce02de94112e1c";

function mockResponse({ status = 200, body = "", headers = {} } = {}) {
  const normalizedHeaders = new Map(
    Object.entries(headers).map(([k, v]) => [k.toLowerCase(), String(v)])
  );
  const rawText = typeof body === "string" ? body : JSON.stringify(body);
  return {
    ok: status >= 200 && status < 300,
    status,
    headers: {
      get: (name) => normalizedHeaders.get(name.toLowerCase()) ?? null,
    },
    text: async () => rawText,
    json: async () => JSON.parse(rawText),
  };
}

describe("api-client validators", () => {
  it("validates playerTag strictly against SubmitRunRequest regex", () => {
    assert.equal(validatePlayerTag("Orfeu_01").valid, true);
    assert.equal(validatePlayerTag("a").valid, false);
    assert.equal(validatePlayerTag("invalid space").valid, false);
    assert.equal(validatePlayerTag("bad@tag!").valid, false);
    assert.equal(validatePlayerTag("a".repeat(33)).valid, false);
    assert.equal(validatePlayerTag("  Pro-Player_99 ").value, "Pro-Player_99");
  });

  it("validates SHA-256 and normalizes to lowercase", () => {
    assert.equal(normalizeSha256(VALID_SHA.toUpperCase()), VALID_SHA);
    assert.throws(() => normalizeSha256("short"), ApiError);
  });

  it("validates upload file extension and 20 MB cap", () => {
    assert.equal(validateUploadFile({ name: "boss.MP3", size: 1024 }).valid, true);
    assert.equal(validateUploadFile({ name: "song.ogg", size: 4096 }).valid, true);
    assert.equal(validateUploadFile({ name: "clip.wav", size: 2048 }).valid, true);
    assert.equal(validateUploadFile({ name: "malware.exe", size: 1024 }).valid, false);
    assert.equal(validateUploadFile({ name: "empty.mp3", size: 0 }).valid, false);
    assert.equal(
      validateUploadFile({ name: "huge.wav", size: MAX_UPLOAD_SIZE_BYTES + 1 }).valid,
      false
    );
  });
});

describe("createApiClient REST & SSE contracts", () => {
  it("detects API ONLINE vs STATIC DEMO via checkHealth", async () => {
    const upClient = createApiClient({
      fetchImpl: async () =>
        mockResponse({ status: 200, body: { status: "UP", dependencies: { redis: { status: "UP" } } } }),
    });
    const upRes = await upClient.checkHealth();
    assert.equal(upRes.online, true);
    assert.equal(upRes.status, "UP");

    const downClient = createApiClient({
      fetchImpl: async () => {
        throw new Error("ECONNREFUSED");
      },
    });
    const downRes = await downClient.checkHealth();
    assert.equal(downRes.online, false);
  });

  it("handles 200 OK SHA-256 cache hit and 429 ProblemDetail with Retry-After", async () => {
    const cacheClient = createApiClient({
      fetchImpl: async () =>
        mockResponse({
          status: 200,
          headers: { "x-ratelimit-limit": "5", "x-ratelimit-remaining": "4" },
          body: {
            trackSha256: VALID_SHA,
            jobId: null,
            status: "COMPLETED",
            deduplicated: true,
            cacheHit: true,
            title: "Battle Theme",
            artist: "Wolfgang_",
            streamUrl: null,
            chartUrl: `/api/tracks/${VALID_SHA}/chart`,
          },
        }),
    });

    const blob = new Blob(["ID3fake"], { type: "audio/mpeg" });
    blob.name = "battle.mp3";
    const uploadRes = await cacheClient.uploadTrack({ file: blob, title: "Battle Theme" });
    assert.equal(uploadRes.status, 200);
    assert.equal(uploadRes.cacheHit, true);
    assert.equal(uploadRes.readyImmediately, true);
    assert.equal(uploadRes.rateLimit.remaining, 4);

    const limitedClient = createApiClient({
      fetchImpl: async () =>
        mockResponse({
          status: 429,
          headers: { "retry-after": "18", "x-ratelimit-remaining": "0" },
          body: { title: "Too Many Requests", detail: "Rate limit exceeded" },
        }),
    });

    await assert.rejects(
      () => limitedClient.uploadTrack({ file: blob }),
      (err) => err instanceof ApiError && err.status === 429 && err.retryAfterSec === 18
    );
  });

  it("subscribes to SSE job-status and falls back to GET /jobs/{id} on stream error", async () => {
    let emitted = [];
    class FakeEventSource {
      constructor(url) {
        this.url = url;
        this.listeners = new Map();
        this.closed = false;
        queueMicrotask(() => {
          const fn = this.listeners.get("job-status");
          if (fn) {
            fn({
              data: JSON.stringify({
                jobId: "job-1",
                trackSha256: VALID_SHA,
                status: "PROCESSING",
                workerId: "worker-abc",
              }),
            });
          }
          if (this.onerror) {
            this.onerror(new Event("error"));
          }
        });
      }
      addEventListener(type, fn) {
        this.listeners.set(type, fn);
      }
      close() {
        this.closed = true;
      }
    }

    const client = createApiClient({
      EventSourceImpl: FakeEventSource,
      fetchImpl: async () =>
        mockResponse({
          status: 200,
          body: {
            jobId: "job-1",
            trackSha256: VALID_SHA,
            status: "COMPLETED",
            workerId: "worker-abc",
            processingMs: 312,
          },
        }),
    });

    await new Promise((resolve) => {
      client.subscribeJobStream("job-1", {
        fallbackPollMs: 10,
        onStatus: (dto) => {
          emitted.push(dto.status);
        },
        onClose: () => resolve(),
      });
    });

    assert.deepEqual(emitted, ["PROCESSING", "COMPLETED"]);
  });

  it("reads X-Cache header on getTrackChart and getLeaderboard", async () => {
    const client = createApiClient({
      fetchImpl: async (url) => {
        if (String(url).endsWith("/chart")) {
          return mockResponse({
            status: 200,
            headers: { "x-cache": "HIT" },
            body: { schema_version: "1.0", bpm: 120, beats: [{ time_sec: 0 }] },
          });
        }
        return mockResponse({
          status: 200,
          headers: { "x-cache": "MISS" },
          body: { trackSha256: VALID_SHA, page: 0, size: 20, totalPlayers: 1, totalPages: 1, entries: [] },
        });
      },
    });

    const chart = await client.getTrackChart(VALID_SHA);
    assert.equal(chart.cacheStatus, "HIT");
    assert.equal(chart.parsed.bpm, 120);

    const lb = await client.getLeaderboard(VALID_SHA, { page: 0, size: 20 });
    assert.equal(lb.cacheStatus, "MISS");
    assert.equal(lb.data.totalPlayers, 1);
  });
});
