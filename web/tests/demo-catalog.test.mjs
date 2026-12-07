import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  filterCatalogTracks,
  formatDurationSec,
  loadLocalBest,
  loadSavedPlayerTag,
  mergeCatalogTracks,
  saveLocalBest,
  savePlayerTag,
} from "../js/demo-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CATALOG_FILE = path.resolve(__dirname, "../assets/demos/catalog.json");

function createMemoryStorage() {
  const store = new Map();
  return {
    getItem: (key) => (store.has(key) ? store.get(key) : null),
    setItem: (key, val) => store.set(key, String(val)),
    removeItem: (key) => store.delete(key),
  };
}

describe("demo-catalog & local best persistence", () => {
  it("formats duration as MM:SS", () => {
    assert.equal(formatDurationSec(0), "00:00");
    assert.equal(formatDurationSec(57.31), "00:57");
    assert.equal(formatDurationSec(123.43), "02:03");
    assert.equal(formatDurationSec(192.0), "03:12");
  });

  it("stores and preserves only higher personal best scores in localStorage", () => {
    const storage = createMemoryStorage();
    const sha = "a".repeat(64);

    assert.equal(loadLocalBest(sha, storage), null);

    const first = saveLocalBest(
      sha,
      { score: 12400, accuracy: 91.5, maxCombo: 24, telemetryJson: { rank: "S", outcome: "VICTORY" } },
      storage
    );
    assert.equal(first.personalBest, true);
    assert.equal(first.record.score, 12400);

    const lower = saveLocalBest(
      sha,
      { score: 9800, accuracy: 82.0, maxCombo: 15, telemetryJson: { rank: "A", outcome: "VICTORY" } },
      storage
    );
    assert.equal(lower.personalBest, false);
    assert.equal(loadLocalBest(sha, storage).score, 12400);

    const higher = saveLocalBest(
      sha,
      { score: 18900, accuracy: 96.2, maxCombo: 42, telemetryJson: { rank: "S", outcome: "VICTORY" } },
      storage
    );
    assert.equal(higher.personalBest, true);
    assert.equal(loadLocalBest(sha, storage).score, 18900);
  });

  it("persists playerTag cleanly in storage", () => {
    const storage = createMemoryStorage();
    assert.equal(loadSavedPlayerTag(storage), "");
    savePlayerTag("  Orfeu_BR ", storage);
    assert.equal(loadSavedPlayerTag(storage), "Orfeu_BR");
  });

  it("validates generated web/assets/demos/catalog.json structure", async () => {
    const raw = await readFile(CATALOG_FILE, "utf8");
    const catalog = JSON.parse(raw);
    assert.equal(catalog.schema_version, "1.0");
    assert.ok(catalog.tracks.length >= 4 && catalog.tracks.length <= 5);
    for (const track of catalog.tracks) {
      assert.equal(track.license, "CC0-1.0");
      assert.match(track.sha256, /^[0-9a-f]{64}$/);
      assert.ok(track.bpm >= 30 && track.bpm <= 300);
      assert.ok(track.duration_sec > 20.5);
      assert.ok(track.audio_url.endsWith(".mp3"));
      assert.ok(track.chart_url.endsWith(".chart.json"));
    }
  });

  it("merges API library tracks with CC0 demos without duplicate SHA-256 and filters by name/artist", () => {
    const shaDemo = "1".repeat(64);
    const shaUpload = "2".repeat(64);
    const merged = mergeCatalogTracks({
      apiItems: [
        {
          trackSha256: shaUpload,
          title: "Phonk Cathedral",
          artist: "TikTok DJ",
          bpm: 140,
          durationSec: 65,
          playersCount: 5,
          topScore: 42000,
          audioUrl: `/api/tracks/${shaUpload}/audio`,
          chartUrl: `/api/tracks/${shaUpload}/chart`,
        },
        {
          trackSha256: shaDemo,
          title: "Battle Theme",
          artist: "Wolfgang_",
          bpm: 132,
          durationSec: 120,
          playersCount: 9,
          topScore: 88000,
          audioUrl: `/api/tracks/${shaDemo}/audio`,
          chartUrl: `/api/tracks/${shaDemo}/chart`,
        },
      ],
      demoTracks: [
        {
          id: "cathedral-battle",
          sha256: shaDemo,
          title: "Battle Theme",
          artist: "Wolfgang_",
          bpm: 132,
          duration_sec: 120,
          audio_url: "./assets/demos/cathedral-battle.mp3",
          chart_url: "./assets/demos/cathedral-battle.chart.json",
          license: "CC0-1.0",
        },
        {
          id: "astral",
          sha256: "3".repeat(64),
          title: "Astral Synthwave",
          artist: "CC0 Composer",
          bpm: 118,
          duration_sec: 95,
          audio_url: "./assets/demos/astral.mp3",
          chart_url: "./assets/demos/astral.chart.json",
          license: "CC0-1.0",
        },
      ],
    });

    assert.equal(merged.length, 3);
    assert.equal(merged[0].sourceType, "API");
    assert.equal(merged[0].audio_url, `/api/tracks/${shaUpload}/audio`);
    assert.equal(merged[1].inApi, true);
    assert.equal(merged[1].playersCount, 9);

    const byName = filterCatalogTracks(merged, { query: "phonk" });
    assert.equal(byName.length, 1);
    assert.equal(byName[0].sha256, shaUpload);

    const byArtist = filterCatalogTracks(merged, { query: "wolfgang" });
    assert.equal(byArtist.length, 1);
    assert.equal(byArtist[0].sha256, shaDemo);

    const libraryOnly = filterCatalogTracks(merged, { filter: "LIBRARY" });
    assert.equal(libraryOnly.length, 2);

    const demosOnly = filterCatalogTracks(merged, { filter: "DEMO" });
    assert.equal(demosOnly.length, 2);
  });
});
