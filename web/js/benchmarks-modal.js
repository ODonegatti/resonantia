/**
 * RESONANTIA — Modal "Desempenho" (Benchmarks reais k6 + PyTorch TCN)
 * Consome web/assets/benchmarks/benchmarks.v1.json via benchmarks-core.js.
 */

import {
  BENCHMARKS_DATA_URL,
  fetchBenchmarksData,
  formatF1,
  formatMs,
  formatNumber,
  formatPercent,
} from "./benchmarks-core.js";

function el(tag, className = "", text = "") {
  const node = document.createElement(tag);
  if (className) {
    node.className = className;
  }
  if (text !== "") {
    node.textContent = text;
  }
  return node;
}

function appendDefinitionRow(listEl, term, value) {
  const row = el("div", "bench-metric-row");
  const dt = el("dt", "bench-metric-term", term);
  const dd = el("dd", "bench-metric-val", value);
  row.append(dt, dd);
  listEl.appendChild(row);
}

function createGaugeComparison({ label, measuredMs, budgetMs, subtitle }) {
  const wrap = el("div", "bench-gauge");
  const head = el("div", "bench-gauge-head");
  head.append(
    el("span", "bench-gauge-label", label),
    el("strong", "bench-gauge-value", `${formatMs(measuredMs)} / meta < ${formatNumber(budgetMs, 0)} ms`)
  );

  const track = el("div", "bench-bar-track");
  track.setAttribute("role", "img");
  const withinBudget = measuredMs <= budgetMs;
  track.setAttribute(
    "aria-label",
    `${label}: medido ${formatMs(measuredMs)} (${withinBudget ? "dentro" : "acima"} da meta de ${formatNumber(budgetMs, 0)} ms)`
  );

  const pct = Math.max(2, Math.min(100, (measuredMs / Math.max(1, budgetMs)) * 100));
  const fill = el("div", `bench-bar-fill ${withinBudget ? "bench-bar-emerald" : "bench-bar-crimson"}`);
  fill.style.width = `${pct.toFixed(1)}%`;
  track.appendChild(fill);

  wrap.append(head, track);
  if (subtitle) {
    wrap.appendChild(el("p", "bench-gauge-sub", subtitle));
  }
  return wrap;
}

function renderScaleSection(vm) {
  const section = el("section", "bench-section");
  const head = el("div", "bench-section-head");
  head.append(
    el("h3", "bench-section-title", "Escala Horizontal de Workers"),
    el(
      "p",
      "bench-section-sub",
      `Rajada simultânea de ${vm.meta.batchSize} músicas MP3 distintas de ${vm.meta.scaleTrackDurationSec}s processadas via Redis Streams`
    )
  );
  section.appendChild(head);

  const list = el("div", "bench-scale-list");
  for (const run of vm.scaleRuns) {
    const row = el("div", "bench-scale-row");

    const top = el("div", "bench-scale-top");
    const titleGroup = el("div", "bench-scale-title-group");
    titleGroup.append(
      el("span", "bench-scale-workers", run.label),
      el("span", "bench-speedup-pill", `${formatNumber(run.speedupVs1w, 2)}×`)
    );

    const stats = el("div", "bench-scale-stats");
    stats.append(
      el("span", "bench-mono-strong", `${formatNumber(run.throughputTracksPerMin, 2)} faixas/min`),
      el("span", "bench-mono-muted", `${formatNumber(run.wallClockSec, 2)} s total`),
      el("span", "bench-mono-muted", `E2E p95 ${formatMs(run.jobE2eP95Ms, 0)}`)
    );
    top.append(titleGroup, stats);

    const barTrack = el("div", "bench-bar-track");
    const barFill = el("div", "bench-bar-fill bench-bar-sapphire");
    barFill.style.width = `${Math.max(4, run.throughputBarPct)}%`;
    barTrack.appendChild(barFill);

    const distWrap = el("div", "bench-dist-row");
    const distLabel = el(
      "span",
      "bench-dist-label",
      `Distribuição (${run.completed}/${run.batchSize} concluídas · XPENDING ${run.xpendingAfter} · DLQ ${run.dlqAfter}):`
    );
    const distChips = el("div", "bench-dist-chips");
    const tones = ["sapphire", "emerald", "brass", "amber"];
    run.workerDistribution.forEach((w, idx) => {
      const chip = el("span", "bench-worker-chip");
      chip.dataset.tone = tones[idx % tones.length];
      chip.textContent = `${w.label}: ${w.count}`;
      chip.title = `${w.workerId} (${w.count} faixas · ${formatNumber(w.sharePct, 0)}%)`;
      distChips.appendChild(chip);
    });
    distWrap.append(distLabel, distChips);

    row.append(top, barTrack, distWrap);
    list.appendChild(row);
  }
  section.appendChild(list);
  return section;
}

function renderSplitLoadSections(vm) {
  const grid = el("div", "bench-split-grid");

  // Left: Dedup SHA-256
  const dedupCol = el("section", "bench-section");
  const dedupHead = el("div", "bench-section-head");
  dedupHead.append(
    el("h3", "bench-section-title", `Deduplicação SHA-256 (${vm.dedupCache.vus} VUs)`),
    el("p", "bench-section-sub", "Reenvio concorrente do mesmo áudio sem reprocessamento")
  );
  dedupCol.appendChild(dedupHead);

  dedupCol.appendChild(
    createGaugeComparison({
      label: "Upload duplicado (p95)",
      measuredMs: vm.dedupCache.uploadP95Ms,
      budgetMs: 25,
      subtitle: `p50 ${formatMs(vm.dedupCache.uploadP50Ms)} · máximo ${formatMs(vm.dedupCache.uploadMaxMs)}`,
    })
  );
  dedupCol.appendChild(
    createGaugeComparison({
      label: `Leitura de partitura (${vm.dedupCache.chartVus} VUs)`,
      measuredMs: vm.dedupCache.chartHitP95Ms,
      budgetMs: 20,
      subtitle: `p50 ${formatMs(vm.dedupCache.chartHitP50Ms)} · ${formatPercent(vm.dedupCache.chartCacheHitRate, 1)} cache hit`,
    })
  );

  const dedupList = el("dl", "bench-metric-list");
  appendDefinitionRow(dedupList, "Uploads concorrentes avaliados", formatNumber(vm.dedupCache.totalDedupUploads, 0));
  appendDefinitionRow(dedupList, "Taxa de SHA-256 Cache Hit", formatPercent(vm.dedupCache.cacheHitRate, 2));
  appendDefinitionRow(dedupList, "Jobs duplicados no banco", formatNumber(vm.dedupCache.duplicateJobsCreated, 0));
  appendDefinitionRow(dedupList, "Taxa de falha HTTP", formatPercent(vm.dedupCache.httpReqFailedRate, 2));
  dedupCol.appendChild(dedupList);

  // Right: Leaderboard + Rate Limit 429
  const lbCol = el("section", "bench-section bench-split-divider");
  const lbHead = el("div", "bench-section-head");
  lbHead.append(
    el("h3", "bench-section-title", `Rankings ZSET & Rate Limit (${vm.leaderboardStress.peakReadVus} VUs)`),
    el("p", "bench-section-sub", "Leituras massivas paginadas em paralelo a escritas e proteção 429")
  );
  lbCol.appendChild(lbHead);

  lbCol.appendChild(
    createGaugeComparison({
      label: "Leitura do placar (p95)",
      measuredMs: vm.leaderboardStress.readP95Ms,
      budgetMs: 50,
      subtitle: `p50 ${formatMs(vm.leaderboardStress.readP50Ms)} · ${formatPercent(vm.leaderboardStress.readCacheHitRate, 1)} Redis ZSET hit`,
    })
  );

  const lbList = el("dl", "bench-metric-list");
  appendDefinitionRow(lbList, "Total de requisições", formatNumber(vm.leaderboardStress.totalRequests, 0));
  appendDefinitionRow(lbList, "Vazão sustentada", `${formatNumber(vm.leaderboardStress.requestsPerSec, 1)} req/s`);
  appendDefinitionRow(
    lbList,
    "Escritas persistidas (201 Created)",
    `${formatNumber(vm.leaderboardStress.write201Count, 0)} (p95 ${formatMs(vm.leaderboardStress.write201P95Ms)})`
  );
  appendDefinitionRow(
    lbList,
    "Bloqueios reais (429 Too Many Requests)",
    `${formatNumber(vm.leaderboardStress.rateLimit429Count, 0)} (p95 ${formatMs(vm.leaderboardStress.rateLimit429P95Ms)})`
  );
  appendDefinitionRow(lbList, "Erros inesperados", formatNumber(vm.leaderboardStress.unexpectedErrors, 0));
  lbCol.appendChild(lbList);

  grid.append(dedupCol, lbCol);
  return grid;
}

function renderMlAccuracySection(vm) {
  const section = el("section", "bench-section");
  const head = el("div", "bench-section-head");
  head.append(
    el("h3", "bench-section-title", "Modelo PyTorch ResonantiaTCN v1"),
    el(
      "p",
      "bench-section-sub",
      `${formatNumber(vm.mlModel.modelSizeMb, 2)} MB · ${formatNumber(vm.mlModel.totalParameters, 0)} parâmetros · campo receptivo ${formatNumber(vm.mlModel.receptiveFieldSec, 2)} s · tolerância ±70 ms`
    )
  );
  section.appendChild(head);

  const macroStrip = el("div", "bench-macro-strip");
  const macroItems = [
    ["Macro-F1 Batida (Beat)", formatF1(vm.mlModel.macroF1.beat)],
    ["Macro-F1 Compasso (Downbeat)", formatF1(vm.mlModel.macroF1.downbeat)],
    ["Macro-F1 Ataque (Onset)", formatF1(vm.mlModel.macroF1.onset)],
  ];
  for (const [label, val] of macroItems) {
    const cell = el("div", "bench-macro-cell");
    cell.append(el("span", "bench-macro-label", label), el("strong", "bench-macro-val", val));
    macroStrip.appendChild(cell);
  }
  section.appendChild(macroStrip);

  const dsGrid = el("div", "bench-ds-grid");
  for (const ds of vm.mlModel.datasets) {
    const col = el("div", "bench-ds-col");
    const colHead = el("div", "bench-ds-head");
    colHead.append(
      el("span", "bench-ds-name", ds.label),
      el("span", "bench-mono-muted", `${ds.numTracks} faixas`)
    );
    col.appendChild(colHead);

    const bars = [
      { label: "Beat", f1: ds.beatF1, pct: ds.beatPct, mae: ds.beatMaeMs, tone: "sapphire" },
      { label: "Downbeat", f1: ds.downbeatF1, pct: ds.downbeatPct, mae: ds.downbeatMaeMs, tone: "brass" },
    ];
    if (ds.onsetF1 !== null) {
      bars.push({ label: "Onset", f1: ds.onsetF1, pct: ds.onsetPct, mae: ds.onsetMaeMs, tone: "emerald" });
    }

    for (const metric of bars) {
      const mRow = el("div", "bench-ds-metric");
      const mTop = el("div", "bench-ds-metric-top");
      mTop.append(
        el("span", "", metric.label),
        el("span", "bench-mono-strong", `${formatF1(metric.f1)} (${formatMs(metric.mae, 1)} erro)`)
      );
      const track = el("div", "bench-bar-track bench-bar-compact");
      const fill = el("div", `bench-bar-fill bench-bar-${metric.tone}`);
      fill.style.width = `${Math.max(2, metric.pct)}%`;
      track.appendChild(fill);
      mRow.append(mTop, track);
      col.appendChild(mRow);
    }
    dsGrid.appendChild(col);
  }
  section.appendChild(dsGrid);
  return section;
}

function renderMlLatencySection(vm) {
  const section = el("section", "bench-section");
  const head = el("div", "bench-section-head");
  head.append(
    el("h3", "bench-section-title", "Latência em CPU (Faixa de 3 Minutos)"),
    el(
      "p",
      "bench-section-sub",
      "Decomposição real do pipeline ponta a ponta por número de threads CPU (sem GPU)"
    )
  );
  section.appendChild(head);

  const legend = el("div", "bench-legend");
  const legendItems = [
    ["Log-Mel Spectrogram", "sapphire"],
    ["Inferência TCN", "brass"],
    ["Pós-processamento", "emerald"],
  ];
  for (const [text, tone] of legendItems) {
    const item = el("span", "bench-legend-item");
    const swatch = el("span", `bench-legend-swatch bench-bar-${tone}`);
    item.append(swatch, document.createTextNode(text));
    legend.appendChild(item);
  }
  section.appendChild(legend);

  const list = el("div", "bench-cpu-list");
  for (const row of vm.mlModel.cpuLatencyDetail) {
    const item = el("div", "bench-cpu-row");
    const top = el("div", "bench-cpu-top");
    const left = el("div", "bench-scale-title-group");
    left.append(
      el("span", "bench-scale-workers", `${row.numThreads} ${row.numThreads === 1 ? "Thread" : "Threads"}`),
      el("span", "bench-speedup-pill", `${formatNumber(row.realtimeFactor, 0)}× tempo real`)
    );
    const right = el("div", "bench-scale-stats");
    right.append(
      el("span", "bench-mono-strong", formatMs(row.endToEndMeanMs, 1)),
      el("span", "bench-mono-muted", `p95 ${formatMs(row.endToEndP95Ms, 1)}`),
      el("span", "bench-mono-muted", `speedup ${formatNumber(row.speedupVs1t, 2)}×`)
    );
    top.append(left, right);

    const outerTrack = el("div", "bench-cpu-outer-track");
    const stackedBar = el("div", "bench-cpu-stacked-bar");
    stackedBar.style.width = `${Math.max(12, row.totalBarPct)}%`;

    const segMel = el("span", "bench-seg bench-bar-sapphire");
    segMel.style.width = `${row.logMelPct}%`;
    segMel.title = `Log-Mel: ${formatMs(row.logMelMs, 1)}`;

    const segInf = el("span", "bench-seg bench-bar-brass");
    segInf.style.width = `${row.inferencePct}%`;
    segInf.title = `Inferência TCN: ${formatMs(row.inferenceMs, 1)}`;

    const segPost = el("span", "bench-seg bench-bar-emerald");
    segPost.style.width = `${row.postprocessPct}%`;
    segPost.title = `Pós-processamento: ${formatMs(row.postprocessMs, 1)}`;

    stackedBar.append(segMel, segInf, segPost);
    outerTrack.appendChild(stackedBar);

    const breakdownText = el(
      "p",
      "bench-cpu-breakdown",
      `Log-Mel ${formatMs(row.logMelMs, 1)} · Inferência ${formatMs(row.inferenceMs, 1)} · Pós-proc ${formatMs(row.postprocessMs, 1)}`
    );

    item.append(top, outerTrack, breakdownText);
    list.appendChild(item);
  }
  section.appendChild(list);
  return section;
}

export function initBenchmarksModal({
  fetchImpl = (...args) => globalThis.fetch(...args),
  dataUrl = BENCHMARKS_DATA_URL,
  onOpen = () => {},
  onClose = () => {},
} = {}) {
  const triggerBtn = document.getElementById("btn-benchmarks");
  const backdrop = document.getElementById("benchmarks-modal");
  const btnClose = document.getElementById("btn-benchmarks-close");
  const btnCloseFooter = document.getElementById("btn-benchmarks-close-footer");
  const tabButtons = document.querySelectorAll("[data-bench-tab]");

  const loadingBox = document.getElementById("bench-loading-box");
  const errorBox = document.getElementById("bench-error-box");
  const errorMsgEl = document.getElementById("bench-error-msg");
  const btnRetry = document.getElementById("btn-benchmarks-retry");
  const contentBox = document.getElementById("bench-content-box");
  const kpiStripEl = document.getElementById("bench-kpi-strip");
  const panelK6El = document.getElementById("bench-panel-k6");
  const panelMlEl = document.getElementById("bench-panel-ml");
  const metaFootEl = document.getElementById("bench-meta-foot");

  if (!backdrop) {
    return {
      open: async () => {},
      close: async () => {},
      isOpen: () => false,
    };
  }

  let isOpenState = false;
  let activeTab = "k6";
  let cachedVm = null;
  let loadingPromise = null;

  const syncTabsUi = () => {
    tabButtons.forEach((btn) => {
      const isSelected = btn.dataset.benchTab === activeTab;
      btn.classList.toggle("is-active", isSelected);
      btn.setAttribute("aria-selected", isSelected ? "true" : "false");
    });
    panelK6El?.classList.toggle("is-hidden", activeTab !== "k6");
    panelMlEl?.classList.toggle("is-hidden", activeTab !== "ml");
  };

  const renderViewModel = (vm) => {
    if (kpiStripEl) {
      kpiStripEl.innerHTML = "";
      for (const kpi of vm.headlineKpis) {
        const cell = el("div", "bench-kpi-cell");
        cell.dataset.tone = kpi.tone;
        cell.append(
          el("span", "bench-kpi-label", kpi.label),
          el("strong", "bench-kpi-value", kpi.value),
          el("span", "bench-kpi-detail", kpi.detail)
        );
        kpiStripEl.appendChild(cell);
      }
    }

    if (panelK6El) {
      panelK6El.innerHTML = "";
      panelK6El.append(renderScaleSection(vm), renderSplitLoadSections(vm));
    }

    if (panelMlEl) {
      panelMlEl.innerHTML = "";
      panelMlEl.append(renderMlAccuracySection(vm), renderMlLatencySection(vm));
    }

    if (metaFootEl) {
      metaFootEl.textContent = `Execução real em ${vm.meta.generatedAtLabel} · ${vm.meta.hostLogicalCpus} CPUs lógicas · ${vm.meta.k6Image} · ${vm.mlModel.modelFile}`;
    }
    syncTabsUi();
  };

  const setViewState = (mode, errorMessage = "") => {
    loadingBox?.classList.toggle("is-hidden", mode !== "loading");
    errorBox?.classList.toggle("is-hidden", mode !== "error");
    contentBox?.classList.toggle("is-hidden", mode !== "ready");
    if (errorMsgEl && errorMessage) {
      errorMsgEl.textContent = errorMessage;
    }
  };

  const loadData = async (force = false) => {
    if (cachedVm && !force) {
      renderViewModel(cachedVm);
      setViewState("ready");
      return cachedVm;
    }
    if (loadingPromise) {
      return loadingPromise;
    }
    setViewState("loading");
    loadingPromise = fetchBenchmarksData({ url: dataUrl, fetchImpl })
      .then((vm) => {
        cachedVm = vm;
        renderViewModel(vm);
        setViewState("ready");
        return vm;
      })
      .catch((err) => {
        const msg = err instanceof Error ? err.message : "Não foi possível carregar os benchmarks.";
        setViewState("error", msg);
        return null;
      })
      .finally(() => {
        loadingPromise = null;
      });
    return loadingPromise;
  };

  const open = async () => {
    if (isOpenState) {
      return;
    }
    isOpenState = true;
    backdrop.classList.remove("is-hidden");
    backdrop.setAttribute("aria-hidden", "false");
    await onOpen();
    btnClose?.focus();
    await loadData(false);
  };

  const close = async () => {
    if (!isOpenState) {
      return;
    }
    isOpenState = false;
    backdrop.classList.add("is-hidden");
    backdrop.setAttribute("aria-hidden", "true");
    await onClose({ resumeIfWasPlaying: true });
    if (document.activeElement?.id !== "godot-canvas") {
      triggerBtn?.focus();
    }
  };

  if (triggerBtn) {
    triggerBtn.disabled = false;
    triggerBtn.removeAttribute("title");
    triggerBtn.addEventListener("click", () => {
      void open();
    });
  }
  btnClose?.addEventListener("click", () => {
    void close();
  });
  btnCloseFooter?.addEventListener("click", () => {
    void close();
  });
  btnRetry?.addEventListener("click", () => {
    void loadData(true);
  });

  const tabArray = Array.from(tabButtons);
  tabArray.forEach((btn, idx) => {
    btn.addEventListener("click", () => {
      const targetTab = btn.dataset.benchTab === "ml" ? "ml" : "k6";
      activeTab = targetTab;
      syncTabsUi();
    });
    btn.addEventListener("keydown", (event) => {
      if (tabArray.length < 2) return;
      if (event.key === "ArrowRight" || event.key === "ArrowLeft") {
        event.preventDefault();
        const dir = event.key === "ArrowRight" ? 1 : -1;
        const nextBtn = tabArray[(idx + dir + tabArray.length) % tabArray.length];
        activeTab = nextBtn.dataset.benchTab === "ml" ? "ml" : "k6";
        syncTabsUi();
        nextBtn.focus();
      }
    });
  });

  backdrop.addEventListener("click", (event) => {
    if (event.target === backdrop) {
      void close();
    }
  });

  window.addEventListener("keydown", (event) => {
    if (isOpenState && (event.code === "Escape" || event.key === "Escape")) {
      event.preventDefault();
      void close();
    }
  });

  return {
    open,
    close,
    reload: () => loadData(true),
    isOpen: () => isOpenState,
  };
}
