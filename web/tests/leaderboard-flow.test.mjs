import { describe, it } from "node:test";
import assert from "node:assert/strict";

import { ApiError } from "../js/api-client.js";
import {
  buildSubmitRunPayload,
  submitRunAndRefresh,
  syncDemoTrackToApi,
} from "../js/leaderboard-flow.js";

const SHA = "5f33bce7a6188b2b2bda222ae3dca0a74e28204ca0fa44866cce02de94112e1c";

describe("leaderboard-flow post-run submission & demo sync", () => {
  it("builds 1:1 SubmitRunRequest payload and rejects invalid playerTag", () => {
    assert.throws(() => buildSubmitRunPayload("x", { score: 100 }), ApiError);
    assert.throws(() => buildSubmitRunPayload("bad tag!", { score: 100 }), ApiError);

    const payload = buildSubmitRunPayload("  Orfeu_S7 ", {
      score: 18450,
      accuracy: 93.456,
      maxCombo: 42,
      perfectCount: 38,
      greatCount: 4,
      offBeatCount: 1,
      telemetryJson: { rank: "S", bossShatterBonus: 1500 },
    });
    assert.equal(payload.playerTag, "Orfeu_S7");
    assert.equal(payload.score, 18450);
    assert.equal(payload.accuracy, 93.46);
    assert.equal(payload.telemetryJson.bossShatterBonus, 1500);
  });

  it("submits run and immediately refreshes paginated Redis ZSET leaderboard", async () => {
    const fakeApi = {
      submitRun: async (_sha, body) => ({
        status: 201,
        rateLimit: { limit: 30, remaining: 29 },
        data: {
          runId: "run-1",
          trackSha256: SHA,
          playerTag: body.playerTag,
          score: body.score,
          bestScore: body.score,
          rank: 1,
          personalBest: true,
        },
      }),
      getLeaderboard: async () => ({
        status: 200,
        cacheStatus: "HIT",
        elapsedMs: 4,
        data: {
          trackSha256: SHA,
          page: 0,
          size: 20,
          totalPlayers: 1,
          totalPages: 1,
          entries: [{ rank: 1, playerTag: "Orfeu_S7", score: 18450, accuracy: 93.46, maxCombo: 42 }],
        },
      }),
    };

    const result = await submitRunAndRefresh({
      apiClient: fakeApi,
      sha256: SHA,
      playerTag: "Orfeu_S7",
      runSummary: { score: 18450, accuracy: 93.46, maxCombo: 42, perfectCount: 38, greatCount: 4, offBeatCount: 1 },
    });

    assert.equal(result.submission.rank, 1);
    assert.equal(result.submission.personalBest, true);
    assert.equal(result.cacheStatus, "HIT");
    assert.equal(result.leaderboard.entries.length, 1);
  });

  it("propagates 429 rate-limit error cleanly on submitRun", async () => {
    const fakeApi = {
      submitRun: async () => {
        throw new ApiError("Limite de requisições atingido", { status: 429, retryAfterSec: 25 });
      },
    };
    await assert.rejects(
      () =>
        submitRunAndRefresh({
          apiClient: fakeApi,
          sha256: SHA,
          playerTag: "Orfeu_S7",
          runSummary: { score: 500, accuracy: 80, maxCombo: 5 },
        }),
      (err) => err instanceof ApiError && err.status === 429 && err.retryAfterSec === 25
    );
  });

  it("skips upload in syncDemoTrackToApi when demo track is already ingested", async () => {
    let fetchCalled = false;
    const fakeApi = {
      getTrackMetadata: async () => ({ exists: true, status: 200, data: { sha256: SHA, hasChart: true } }),
    };
    const res = await syncDemoTrackToApi({
      apiClient: fakeApi,
      track: { id: "cathedral-battle", sha256: SHA, audio_url: "./assets/demos/cathedral-battle.mp3" },
      fetchImpl: async () => {
        fetchCalled = true;
        throw new Error("should not fetch");
      },
    });
    assert.equal(res.alreadySynced, true);
    assert.equal(fetchCalled, false);
  });
});
