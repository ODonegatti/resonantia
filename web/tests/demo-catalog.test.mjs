import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  formatDurationSec,
  loadLocalBest,
  loadSavedPlayerTag,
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
});
