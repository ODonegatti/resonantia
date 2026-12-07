import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  BENCHMARKS_DATA_URL,
  buildBenchmarksViewModel,
  fetchBenchmarksData,
  formatF1,
  formatMs,
  formatNumber,
  formatPercent,
  formatUtcTimestamp,
  validateBenchmarksPayload,
} from "../js/benchmarks-core.js";
import { initBenchmarksModal } from "../js/benchmarks-modal.js";

const REPO_BENCHMARKS_PATH = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "..",
  "assets",
  "benchmarks",
  "benchmarks.v1.json"
);

function loadRealBenchmarksJson() {
  return JSON.parse(readFileSync(REPO_BENCHMARKS_PATH, "utf8"));
}

describe("benchmarks-core validation & view-model", () => {
  test("validates and transforms real repository benchmarks.v1.json without NaN", () => {
    const raw = loadRealBenchmarksJson();
    assert.equal(BENCHMARKS_DATA_URL, "./assets/benchmarks/benchmarks.v1.json");
    assert.equal(validateBenchmarksPayload(raw), true);

    const vm = buildBenchmarksViewModel(raw);

    assert.equal(vm.headlineKpis.length, 4);
    assert.equal(vm.scaleRuns.length, 3);
    assert.deepEqual(
      vm.scaleRuns.map((r) => r.workers),
      [1, 2, 4]
    );
    assert.equal(vm.scaleRuns[2].speedupVs1w, 2.1);
    assert.equal(vm.scaleRuns[2].throughputBarPct, 100);
    assert.ok(vm.scaleRuns[0].throughputBarPct > 40 && vm.scaleRuns[0].throughputBarPct < 55);

    assert.equal(vm.scaleRuns[2].workerDistribution.length, 4);
    assert.deepEqual(
      vm.scaleRuns[2].workerDistribution.map((w) => w.count),
      [3, 3, 3, 3]
    );

    assert.equal(vm.dedupCache.vus, 200);
    assert.equal(vm.dedupCache.uploadP95Ms, 6.33);
    assert.equal(vm.dedupCache.duplicateJobsCreated, 0);

    assert.equal(vm.leaderboardStress.peakReadVus, 300);
    assert.equal(vm.leaderboardStress.write201Count, 30);
    assert.equal(vm.leaderboardStress.rateLimit429Count, 45);

    assert.equal(vm.mlModel.totalParameters, 358979);
    assert.equal(vm.mlModel.datasets.length, 3);
    assert.equal(vm.mlModel.cpuLatencyDetail.length, 3);

    for (const row of vm.mlModel.cpuLatencyDetail) {
      const pctSum = row.logMelPct + row.inferencePct + row.postprocessPct;
      assert.ok(Math.abs(pctSum - 100) < 0.25, `stacked pct sum expected ~100, got ${pctSum}`);
    }
  });

  test("rejects malformed or incomplete benchmark payloads", () => {
    assert.throws(() => validateBenchmarksPayload(null), /inválido|incompleto/i);
    assert.throws(() => validateBenchmarksPayload({ schema_version: "2.0" }), /versão|schema/i);
    assert.throws(
      () => validateBenchmarksPayload({ schema_version: "1.0", ml_tcn_v1: {}, k6: { scale_workers: { runs: [] } } }),
      /incompleto|ausente/i
    );
  });

  test("formats numbers, latencies, percentages, and F1 scores deterministically", () => {
    assert.equal(formatMs(6.334), "6,33 ms");
    assert.equal(formatMs(1071.11, 0), "1.071 ms");
    assert.equal(formatPercent(1.0), "100,0%");
    assert.equal(formatPercent(0.9078), "90,8%");
    assert.equal(formatF1(0.999), "0,999");
    assert.equal(formatNumber(358979, 0), "358.979");
    assert.equal(formatNumber(-0.001, 2), "0,00");
    assert.equal(formatUtcTimestamp("2026-12-06T21:51:16Z"), "06/12/2026 21:51 UTC");
    assert.equal(formatUtcTimestamp(""), "Data indisponível");
    assert.equal(formatUtcTimestamp("not-a-date"), "not-a-date");
  });

  test("fetchBenchmarksData loads valid JSON and surfaces HTTP failures cleanly", async () => {
    const raw = loadRealBenchmarksJson();
    const okData = await fetchBenchmarksData({
      fetchImpl: async () => ({
        ok: true,
        status: 200,
        json: async () => raw,
      }),
    });
    assert.equal(okData.mlModel.modelVersion, "resonantia_tcn_v1");

    await assert.rejects(
      () =>
        fetchBenchmarksData({
          fetchImpl: async () => ({
            ok: false,
            status: 404,
            json: async () => ({}),
          }),
        }),
      /404/
    );
  });

  test("initBenchmarksModal gracefully handles missing DOM and supports open/close/tab lifecycle when mounted", async () => {
    const prevDocument = globalThis.document;
    const prevWindow = globalThis.window;
    try {
      globalThis.document = {
        getElementById: () => null,
        querySelectorAll: () => [],
      };
      const noopCtrl = initBenchmarksModal();
      assert.equal(noopCtrl.isOpen(), false);
      await noopCtrl.open();
      assert.equal(noopCtrl.isOpen(), false);

      function makeEl(tagName = "div") {
        const classes = new Set();
        const attrs = new Map();
        const listeners = new Map();
        const children = [];
        return {
          tagName: tagName.toUpperCase(),
          children,
          style: {},
          dataset: {},
          textContent: "",
          disabled: false,
          focused: false,
          classList: {
            add: (...cls) => cls.forEach((c) => classes.add(c)),
            remove: (...cls) => cls.forEach((c) => classes.delete(c)),
            toggle: (c, force) => {
              if (force === undefined) {
                if (classes.has(c)) classes.delete(c);
                else classes.add(c);
              } else if (force) classes.add(c);
              else classes.delete(c);
            },
            contains: (c) => classes.has(c),
          },
          setAttribute: (k, v) => attrs.set(k, String(v)),
          getAttribute: (k) => attrs.get(k) ?? null,
          removeAttribute: (k) => attrs.delete(k),
          addEventListener: (evt, fn) => {
            if (!listeners.has(evt)) listeners.set(evt, []);
            listeners.get(evt).push(fn);
          },
          dispatch: (evt, payload = {}) => {
            for (const fn of listeners.get(evt) || []) fn(payload);
          },
          focus: function () {
            this.focused = true;
          },
          append: (...nodes) => children.push(...nodes),
          appendChild: (node) => children.push(node),
          set innerHTML(val) {
            if (val === "") children.length = 0;
          },
        };
      }

      const ids = {
        "btn-benchmarks": makeEl("button"),
        "benchmarks-modal": makeEl("div"),
        "btn-benchmarks-close": makeEl("button"),
        "btn-benchmarks-close-footer": makeEl("button"),
        "bench-loading-box": makeEl("div"),
        "bench-error-box": makeEl("div"),
        "bench-error-msg": makeEl("p"),
        "btn-benchmarks-retry": makeEl("button"),
        "bench-content-box": makeEl("div"),
        "bench-kpi-strip": makeEl("div"),
        "bench-panel-k6": makeEl("div"),
        "bench-panel-ml": makeEl("div"),
        "bench-meta-foot": makeEl("p"),
      };
      ids["benchmarks-modal"].classList.add("is-hidden");
      const tabK6 = makeEl("button");
      tabK6.dataset.benchTab = "k6";
      const tabMl = makeEl("button");
      tabMl.dataset.benchTab = "ml";
      const winListeners = new Map();

      const canvasEl = makeEl("canvas");
      canvasEl.id = "godot-canvas";

      globalThis.document = {
        activeElement: null,
        getElementById: (id) => ids[id] || null,
        querySelectorAll: (sel) => (sel === "[data-bench-tab]" ? [tabK6, tabMl] : []),
        createElement: (tag) => makeEl(tag),
        createTextNode: (t) => ({ nodeType: 3, textContent: String(t) }),
      };
      globalThis.window = {
        addEventListener: (evt, fn) => {
          if (!winListeners.has(evt)) winListeners.set(evt, []);
          winListeners.get(evt).push(fn);
        },
      };

      let opened = 0;
      let closed = 0;
      let simulateCanvasFocusOnClose = false;
      let shouldFailFetch = true;
      const raw = loadRealBenchmarksJson();
      const ctrl = initBenchmarksModal({
        fetchImpl: async () => {
          if (shouldFailFetch) {
            return { ok: false, status: 503, json: async () => ({}) };
          }
          return { ok: true, status: 200, json: async () => raw };
        },
        onOpen: () => {
          opened += 1;
        },
        onClose: () => {
          closed += 1;
          if (simulateCanvasFocusOnClose) {
            globalThis.document.activeElement = canvasEl;
          }
        },
      });

      // Error state then retry recovery
      await ctrl.open();
      assert.equal(ctrl.isOpen(), true);
      assert.equal(opened, 1);
      assert.equal(ids["bench-error-box"].classList.contains("is-hidden"), false);
      assert.equal(ids["bench-content-box"].classList.contains("is-hidden"), true);

      shouldFailFetch = false;
      ids["btn-benchmarks-retry"].dispatch("click");
      await new Promise((r) => setTimeout(r, 10));
      assert.equal(ids["bench-error-box"].classList.contains("is-hidden"), true);
      assert.equal(ids["bench-content-box"].classList.contains("is-hidden"), false);
      assert.equal(ids["bench-kpi-strip"].children.length, 4);
      assert.equal(ids["bench-panel-ml"].classList.contains("is-hidden"), true);

      tabMl.dispatch("click");
      assert.equal(ids["bench-panel-ml"].classList.contains("is-hidden"), false);
      assert.equal(ids["bench-panel-k6"].classList.contains("is-hidden"), true);

      // Escape close when canvas is NOT active restores focus to trigger button
      ids["btn-benchmarks"].focused = false;
      for (const fn of winListeners.get("keydown") || []) {
        fn({ code: "Escape", key: "Escape", preventDefault() {} });
      }
      await new Promise((r) => setTimeout(r, 0));
      assert.equal(ctrl.isOpen(), false);
      assert.equal(closed, 1);
      assert.equal(ids["btn-benchmarks"].focused, true);

      // Reopen and close via backdrop during active canvas gameplay: must NOT steal focus from #godot-canvas
      simulateCanvasFocusOnClose = true;
      ids["btn-benchmarks"].focused = false;
      await ctrl.open();
      ids["benchmarks-modal"].dispatch("click", { target: ids["benchmarks-modal"] });
      await new Promise((r) => setTimeout(r, 0));
      assert.equal(ctrl.isOpen(), false);
      assert.equal(globalThis.document.activeElement?.id, "godot-canvas");
      assert.equal(ids["btn-benchmarks"].focused, false);
    } finally {
      globalThis.document = prevDocument;
      globalThis.window = prevWindow;
    }
  });
});
