/**
 * RESONANTIA — Web Shell Controller (Sprint 7 — E2E Full Stack & Static Demo)
 * Responsabilidades:
 * 1. Detectar automaticamente modo API ONLINE vs STATIC DEMO via GET /api/health.
 * 2. Carregar catálogo CC0 pré-processado pela ResonantiaTCN (5 faixas) e gerir troca limpa de faixas.
 * 3. Inicializar runtime Single-Thread WebGL2 da Godot 4 no <canvas id="godot-canvas">.
 * 4. Orquestrar ponte bidirecional v2.1 via window.ResonantiaBridge:
 *    - Relogio externo de alta precisao (AudioContext.currentTime -> syncExternalClock ~25Hz)
 *    - Modo faixa completa (loop=false) com notifyAudioEnded() -> Vitoria deterministica
 *    - Sincronia bidirecional de pausa/restart e calibracao persistida em localStorage
 *    - Gestor central de foco de modais (inputs HTML nunca vazam para a Godot).
 */

import { initAdminModal } from "./admin-modal.js";
import { createApiClient } from "./api-client.js";
import { ResonantiaAudioEngine } from "./audio-engine.js";
import { initBenchmarksModal } from "./benchmarks-modal.js";
import {
  clampOffsetMs,
  formatOffsetMs,
  loadSavedOffsetMs,
  saveOffsetMs,
} from "./calibration-core.js";
import { initCalibrationModal } from "./calibration-modal.js";
import {
  fetchDemoCatalog,
  initDemoCatalogModal,
  saveLocalBest,
} from "./demo-catalog.js";
import { initLeaderboardModal } from "./leaderboard-modal.js";
import { initUploadModal } from "./upload-modal.js";

const FALLBACK_CHART_URL = "./assets/demos/spike-120bpm.chart.json";
const FALLBACK_AUDIO_URL = "./assets/demos/spike-120bpm.wav";
const GODOT_EXECUTABLE_BASE = "./game-export/resonantia";
const GODOT_LOADER_SCRIPT = `${GODOT_EXECUTABLE_BASE}.js`;
const API_HEALTH_TIMEOUT_MS = 2000;

const dom = {
  canvas: document.getElementById("godot-canvas"),
  overlay: document.getElementById("stage-overlay"),
  overlayTitle: document.getElementById("overlay-title"),
  overlaySubtitle: document.getElementById("overlay-subtitle"),
  progressTrack: document.getElementById("progress-track"),
  progressFill: document.getElementById("progress-fill"),
  progressLabel: document.getElementById("progress-label"),
  btnPlayDemo: document.getElementById("btn-play-demo"),
  btnPlayDemoLabel: document.querySelector("#btn-play-demo .btn-label"),
  btnUploadTrack: document.getElementById("btn-upload-track"),
  btnCalibrateAudio: document.getElementById("btn-calibrate-audio"),
  btnBenchmarks: document.getElementById("btn-benchmarks"),
  btnTogglePlayback: document.getElementById("btn-toggle-playback"),
  playbackIcon: document.getElementById("playback-icon"),
  playbackLabel: document.getElementById("playback-label"),
  engineHint: document.getElementById("engine-hint"),
  modePill: document.getElementById("mode-pill"),
  modePillText: document.getElementById("mode-pill-text"),
  telemetryTrack: document.getElementById("telemetry-track"),
  telemetryCacheBadge: document.getElementById("telemetry-cache-badge"),
  telemetryOffset: document.getElementById("telemetry-offset"),
  sectionPill: document.getElementById("section-pill"),
  telemetryBarBeat: document.getElementById("telemetry-bar-beat"),
  telemetrySection: document.getElementById("telemetry-section"),
  telemetryBridge: document.getElementById("telemetry-bridge"),
};

const SECTION_LABELS = {
  CALM: "Calma",
  BUILDUP: "Crescendo",
  DROP: "Clímax",
  COOLDOWN: "Alívio",
};

const apiClient = createApiClient({ baseUrl: "/api" });
const audioEngine = new ResonantiaAudioEngine();

const state = {
  apiOnline: false,
  godotReady: false,
  demoStarted: false,
  playing: false,
  paused: false,
  bpm: 120,
  demoTracks: [],
  activeTrack: null,
  activeTrackLoop: false,
  uploadedFileMap: new Map(),
  chartRawJson: "",
  chartMeta: null,
  calibrationOffsetMs: loadSavedOffsetMs(),
  activeModalCount: 0,
  wasPlayingBeforeModal: false,
  syncRafId: null,
  calibrationController: null,
  demoCatalogController: null,
  uploadController: null,
  leaderboardController: null,
  adminController: null,
  benchmarksController: null,
  lastRunSummary: null,
  lastRunLocalBest: null,
  pendingPostRunModal: false,
};

function setBridgeBadge(label, statusKey) {
  if (!dom.telemetryBridge) {
    return;
  }
  dom.telemetryBridge.textContent = label;
  dom.telemetryBridge.dataset.state = statusKey;
}

function setEngineHint(message, variant = "") {
  dom.engineHint.textContent = message;
  dom.engineHint.classList.remove("is-ready", "is-error");
  if (variant) {
    dom.engineHint.classList.add(variant);
  }
}

function setCacheBadge(text = "", tone = "cyan") {
  if (!dom.telemetryCacheBadge) {
    return;
  }
  if (!text) {
    dom.telemetryCacheBadge.classList.add("is-hidden");
    dom.telemetryCacheBadge.textContent = "";
    return;
  }
  dom.telemetryCacheBadge.textContent = text;
  dom.telemetryCacheBadge.dataset.tone = tone;
  dom.telemetryCacheBadge.classList.remove("is-hidden");
}

function updateOffsetBadge() {
  if (dom.telemetryOffset) {
    dom.telemetryOffset.textContent = `Sincronia: ${formatOffsetMs(state.calibrationOffsetMs)}`;
  }
}

function updateModePill() {
  const modeLabel = state.apiOnline ? "Setlist Online" : "Modo Local";
  const bpmRounded = Math.round(state.bpm || 120);
  if (dom.modePill) {
    dom.modePill.dataset.mode = state.apiOnline ? "api" : "static";
  }
  if (dom.modePillText) {
    dom.modePillText.textContent = `${bpmRounded} BPM · ${modeLabel}`;
  }
}

function updateProgress(current, total) {
  if (total > 0) {
    const pct = Math.max(0, Math.min(100, Math.round((current / total) * 100)));
    dom.progressFill.style.width = `${pct}%`;
    dom.progressLabel.textContent = `${pct}%`;
  } else {
    dom.progressFill.style.width = "35%";
    dom.progressLabel.textContent = "Carregando módulos...";
  }
}

function showOverlayError(title, subtitle) {
  dom.overlay.classList.remove("is-hidden");
  dom.overlay.classList.add("is-error");
  dom.overlayTitle.textContent = title;
  dom.overlaySubtitle.textContent = subtitle;
  dom.progressTrack.style.display = "none";
  dom.progressLabel.style.display = "none";
  setBridgeBadge("ERR", "error");
  setEngineHint(title, "is-error");
}

function hideOverlay() {
  dom.overlay.classList.add("is-hidden");
}

function updatePlaybackButton(isPlaying, isPaused = false) {
  state.playing = Boolean(isPlaying);
  state.paused = Boolean(isPaused);
  dom.btnTogglePlayback.disabled = !state.godotReady || !state.demoStarted;
  if (state.playing && !state.paused) {
    dom.playbackIcon.innerHTML = "&#10074;&#10074;";
    dom.playbackLabel.textContent = "Pausar";
  } else {
    dom.playbackIcon.innerHTML = "&#9654;";
    dom.playbackLabel.textContent = state.demoStarted ? "Continuar" : "Tocar";
  }
}

async function onModalOpened() {
  if (state.activeModalCount === 0) {
    state.wasPlayingBeforeModal = audioEngine.isPlaying();
    if (state.wasPlayingBeforeModal) {
      await pauseArenaSession();
    }
    if (document.activeElement === dom.canvas) {
      dom.canvas.blur();
    }
  }
  state.activeModalCount += 1;
}

async function onModalClosed({ resumeIfWasPlaying = true } = {}) {
  state.activeModalCount = Math.max(0, state.activeModalCount - 1);
  if (state.activeModalCount === 0) {
    const shouldResume = resumeIfWasPlaying && state.wasPlayingBeforeModal && state.demoStarted;
    state.wasPlayingBeforeModal = false;
    if (shouldResume) {
      await resumeArenaSession();
    } else if (state.demoStarted) {
      dom.canvas.focus();
    }
  }
}

function applyCalibrationOffsetToGodot(offsetMs, persist = false) {
  const clamped = persist ? saveOffsetMs(offsetMs) : clampOffsetMs(offsetMs);
  state.calibrationOffsetMs = clamped;
  updateOffsetBadge();

  if (
    state.godotReady &&
    window.ResonantiaBridge &&
    typeof window.ResonantiaBridge.setCalibrationOffsetMs === "function"
  ) {
    window.ResonantiaBridge.setCalibrationOffsetMs(clamped);
  }
  return clamped;
}

function startExternalClockSyncLoop() {
  if (state.syncRafId !== null) {
    return;
  }
  let lastSyncMs = -1000;
  let lastPlaying = null;
  const tick = (nowMs) => {
    if (!state.demoStarted) {
      state.syncRafId = null;
      return;
    }
    if (
      state.godotReady &&
      window.ResonantiaBridge &&
      typeof window.ResonantiaBridge.syncExternalClock === "function"
    ) {
      const playingNow = audioEngine.isPlaying();
      if (playingNow !== lastPlaying || nowMs - lastSyncMs >= 40) {
        lastSyncMs = nowMs;
        lastPlaying = playingNow;
        const timeSec = audioEngine.getPlaybackTimeSec();
        const durationSec = audioEngine.getDurationSec();
        window.ResonantiaBridge.syncExternalClock(timeSec, playingNow, durationSec);
      }
    }
    state.syncRafId = window.requestAnimationFrame(tick);
  };
  state.syncRafId = window.requestAnimationFrame(tick);
}

function stopExternalClockSyncLoop() {
  if (state.syncRafId !== null) {
    window.cancelAnimationFrame(state.syncRafId);
    state.syncRafId = null;
  }
}

function applyTelemetry(snapshot) {
  if (!snapshot || typeof snapshot !== "object") {
    return;
  }

  if (snapshot.track_title) {
    const nextTitle = String(snapshot.track_title);
    if (dom.telemetryTrack.textContent !== nextTitle) {
      dom.telemetryTrack.textContent = nextTitle;
    }
  }

  if (typeof snapshot.bpm === "number" && snapshot.bpm > 0 && snapshot.bpm !== state.bpm) {
    state.bpm = snapshot.bpm;
    updateModePill();
  }

  const bar = Number.isFinite(snapshot.bar) ? snapshot.bar : 1;
  const beatInBar = Number.isFinite(snapshot.beat_in_bar) ? snapshot.beat_in_bar : 1;
  const nextBarText = `Compasso ${bar}.${beatInBar}`;
  if (dom.telemetryBarBeat && dom.telemetryBarBeat.textContent !== nextBarText) {
    dom.telemetryBarBeat.textContent = nextBarText;
  }

  const validSections = new Set(["CALM", "BUILDUP", "DROP", "COOLDOWN"]);
  const sectionName = validSections.has(snapshot.section) ? snapshot.section : "CALM";
  if (dom.sectionPill && dom.sectionPill.dataset.section !== sectionName) {
    dom.sectionPill.dataset.section = sectionName;
  }
  const nextSecText = SECTION_LABELS[sectionName] || "Calma";
  if (dom.telemetrySection && dom.telemetrySection.textContent !== nextSecText) {
    dom.telemetrySection.textContent = nextSecText;
  }

  if (Number.isFinite(snapshot.calibration_offset_ms)) {
    const clampedOff = clampOffsetMs(snapshot.calibration_offset_ms);
    if (clampedOff !== state.calibrationOffsetMs) {
      state.calibrationOffsetMs = clampedOff;
      updateOffsetBadge();
    }
  }

  if (snapshot.chart_loaded_via_bridge) {
    setBridgeBadge("OK", "ok");
  }

  updatePlaybackButton(Boolean(snapshot.playing), Boolean(snapshot.paused));
}

function safeParseJson(rawText) {
  if (typeof rawText !== "string" || !rawText.trim()) {
    return null;
  }
  try {
    return JSON.parse(rawText);
  } catch (err) {
    console.warn("[RESONANTIA] Falha ao parsear JSON da bridge:", err);
    return null;
  }
}

function detectWebGL2Support() {
  try {
    const testCanvas = document.createElement("canvas");
    const gl = testCanvas.getContext("webgl2");
    return Boolean(gl);
  } catch {
    return false;
  }
}

async function checkApiHealth() {
  const res = await apiClient.checkHealth({ timeoutMs: API_HEALTH_TIMEOUT_MS });
  state.apiOnline = res.online;
  updateModePill();
  if (dom.btnUploadTrack && state.godotReady) {
    dom.btnUploadTrack.disabled = false;
  }
  if (state.demoCatalogController) {
    state.demoCatalogController.render();
  }
  if (state.uploadController) {
    state.uploadController.syncOnlineView();
  }
  if (state.adminController) {
    await state.adminController.refreshSession();
  }
}

async function loadInitialCatalog() {
  try {
    const catalog = await fetchDemoCatalog();
    state.demoTracks = catalog.tracks;
    const first = state.demoTracks[0];
    state.activeTrack = { ...first, sourceType: "DEMO" };
    state.bpm = first.bpm;
    dom.telemetryTrack.textContent = String(first.title);
    updateModePill();
    return;
  } catch (err) {
    console.warn("[RESONANTIA] Fallback para spike-120bpm:", err);
  }

  const response = await fetch(FALLBACK_CHART_URL, { cache: "no-store" });
  if (!response.ok) {
    throw new Error(`Fixture ${FALLBACK_CHART_URL} retornou HTTP ${response.status}.`);
  }
  const rawText = await response.text();
  const parsed = JSON.parse(rawText);
  state.chartRawJson = rawText;
  state.chartMeta = parsed;
  state.demoTracks = [
    {
      id: "spike-120bpm",
      title: parsed.track?.title || "Spike Cathedral 120 BPM",
      artist: parsed.track?.artist || "RESONANTIA",
      license: "CC0-1.0",
      sha256: parsed.track?.sha256 || "",
      bpm: parsed.bpm || 120,
      duration_sec: parsed.track?.duration_sec || 16,
      difficulty: "EASY",
      drop_count: 1,
      audio_url: FALLBACK_AUDIO_URL,
      chart_url: FALLBACK_CHART_URL,
    },
  ];
  state.activeTrack = { ...state.demoTracks[0], sourceType: "DEMO" };
  state.bpm = parsed.bpm || 120;
  dom.telemetryTrack.textContent = String(state.activeTrack.title);
  updateModePill();
}

function loadScript(src) {
  return new Promise((resolve, reject) => {
    const script = document.createElement("script");
    script.src = src;
    script.async = true;
    script.onload = () => resolve();
    script.onerror = () => reject(new Error(`Não foi possível carregar ${src}.`));
    document.head.appendChild(script);
  });
}

async function launchTrackSession({
  track,
  chartRawJson,
  audioUrl = "",
  audioBlob = null,
  loop = false,
  cacheBadgeText = "",
  cacheBadgeTone = "cyan",
}) {
  if (!state.godotReady || !window.ResonantiaBridge) {
    setEngineHint("Aguardando inicialização da Godot...", "");
    return false;
  }

  stopExternalClockSyncLoop();
  audioEngine.stop();
  dom.btnPlayDemo.disabled = true;
  setEngineHint(`Preparando "${track.title}"...`, "");

  try {
    await audioEngine.ensureContext();
    if (audioBlob) {
      await audioEngine.loadAudioBlob(audioBlob, track.sha256 || track.id);
    } else {
      await audioEngine.loadAudioUrl(audioUrl || track.audio_url);
    }

    const parsedChart = JSON.parse(chartRawJson);
    if (parsedChart.schema_version !== "1.0" || !Array.isArray(parsedChart.beats) || parsedChart.beats.length === 0) {
      throw new Error("EncounterChart JSON v1 inválido.");
    }

    state.chartRawJson = chartRawJson;
    state.chartMeta = parsedChart;
    state.activeTrack = {
      ...track,
      sha256: track.sha256 || parsedChart.track?.sha256 || "",
      title: track.title || parsedChart.track?.title || "Track",
      artist: track.artist || parsedChart.track?.artist || "Unknown",
      bpm: Number(parsedChart.bpm || track.bpm || 120),
      duration_sec: Number(parsedChart.track?.duration_sec || track.duration_sec || audioEngine.getDurationSec()),
    };
    state.activeTrackLoop = Boolean(loop);
    state.bpm = state.activeTrack.bpm;
    updateModePill();
    setCacheBadge(cacheBadgeText, cacheBadgeTone);

    if (typeof window.ResonantiaBridge.setExternalClockMode === "function") {
      window.ResonantiaBridge.setExternalClockMode(true);
    }
    if (typeof window.ResonantiaBridge.setLoopEnabled === "function") {
      window.ResonantiaBridge.setLoopEnabled(state.activeTrackLoop);
    }
    applyCalibrationOffsetToGodot(state.calibrationOffsetMs, false);

    audioEngine.setOnEnded(() => {
      if (!state.activeTrackLoop && state.godotReady && window.ResonantiaBridge) {
        if (typeof window.ResonantiaBridge.syncExternalClock === "function") {
          const dur = audioEngine.getDurationSec();
          window.ResonantiaBridge.syncExternalClock(dur, false, dur);
        }
        if (typeof window.ResonantiaBridge.notifyAudioEnded === "function") {
          window.ResonantiaBridge.notifyAudioEnded();
        }
      }
    });

    window.ResonantiaBridge.loadChartAndStart(chartRawJson, state.activeTrackLoop);
    const syncResult = safeParseJson(window.ResonantiaBridge.lastResultJson);

    if (syncResult && syncResult.ok) {
      await audioEngine.play({ loop: state.activeTrackLoop, offsetSec: 0 });
      state.demoStarted = true;
      dom.btnPlayDemo.classList.add("is-active");
      dom.btnPlayDemoLabel.textContent = "Setlist";
      updatePlaybackButton(true, false);
      startExternalClockSyncLoop();
      dom.canvas.focus();
      setEngineHint(
        `${state.activeTrack.title} (${Math.round(state.bpm)} BPM · sincronia ${formatOffsetMs(state.calibrationOffsetMs)})`,
        "is-ready"
      );
      return true;
    }

    setBridgeBadge("ERR", "error");
    setEngineHint(
      `Não foi possível iniciar a partitura: ${syncResult?.error || "tente novamente."}`,
      "is-error"
    );
    return false;
  } catch (err) {
    console.error("[RESONANTIA] Erro ao iniciar faixa:", err);
    setEngineHint(
      `Erro ao iniciar faixa: ${err instanceof Error ? err.message : String(err)}`,
      "is-error"
    );
    return false;
  } finally {
    dom.btnPlayDemo.disabled = false;
  }
}

async function selectAndPlayCatalogTrack(track) {
  setEngineHint(`Carregando "${track.title}"...`, "");

  if (track.sourceType === "API") {
    const chartRes = await apiClient.getTrackChart(track.sha256);
    const localBlob = state.uploadedFileMap.get(track.sha256) || null;
    const resolvedAudioUrl = track.audio_url || apiClient.getTrackAudioUrl(track.sha256);
    return launchTrackSession({
      track: {
        ...track,
        audio_url: resolvedAudioUrl,
        sourceType: "API",
      },
      chartRawJson: chartRes.rawJson,
      audioUrl: localBlob ? "" : resolvedAudioUrl,
      audioBlob: localBlob,
      loop: false,
      cacheBadgeText: "Setlist",
      cacheBadgeTone: "emerald",
    });
  }

  const response = await fetch(track.chart_url, { cache: "no-store" });
  if (!response.ok) {
    setEngineHint(`Não foi possível carregar a partitura de "${track.title}".`, "is-error");
    return false;
  }
  const rawJson = await response.text();
  const isLoop = Number(track.duration_sec || 0) <= 20.5;
  return launchTrackSession({
    track: { ...track, sourceType: "DEMO" },
    chartRawJson: rawJson,
    audioUrl: track.audio_url,
    loop: isLoop,
    cacheBadgeText: "Oficial",
    cacheBadgeTone: "cyan",
  });
}

function registerGlobalCallbacks() {
  window.onResonantiaGodotReady = () => {
    state.godotReady = true;
    hideOverlay();
    dom.btnPlayDemo.disabled = false;
    if (dom.btnCalibrateAudio) {
      dom.btnCalibrateAudio.disabled = false;
    }
    if (dom.btnUploadTrack) {
      dom.btnUploadTrack.disabled = false;
    }
    setBridgeBadge("OK", "ready");
    setEngineHint(
      `Arena pronta! Escolha uma música no Setlist ou envie uma nova faixa (${formatOffsetMs(state.calibrationOffsetMs)}).`,
      "is-ready"
    );

    if (window.ResonantiaBridge && typeof window.ResonantiaBridge.setExternalClockMode === "function") {
      window.ResonantiaBridge.setExternalClockMode(true);
    }
    applyCalibrationOffsetToGodot(state.calibrationOffsetMs, false);

    if (window.ResonantiaBridge && window.ResonantiaBridge.lastTelemetryJson) {
      const initialTelemetry = safeParseJson(window.ResonantiaBridge.lastTelemetryJson);
      applyTelemetry(initialTelemetry);
    }
  };

  window.onResonantiaTelemetry = (telemetryJson) => {
    const snapshot = safeParseJson(telemetryJson);
    applyTelemetry(snapshot);
  };

  window.onResonantiaResult = (resultJson) => {
    const result = safeParseJson(resultJson);
    if (!result) {
      return;
    }
    if (!result.ok) {
      setBridgeBadge("ERR", "error");
      setEngineHint(`Erro ao iniciar partida: ${result.error || "tente novamente."}`, "is-error");
      return;
    }
    if (result.action === "loadChartAndStart" || result.action === "loadChart") {
      setBridgeBadge("OK", "ok");
    }
    if (result.telemetry) {
      applyTelemetry(result.telemetry);
    }
  };

  window.onResonantiaPauseRequested = async (shouldPause) => {
    if (!state.demoStarted) {
      return;
    }
    if (shouldPause) {
      audioEngine.pause();
      updatePlaybackButton(false, true);
    } else {
      await audioEngine.resume();
      updatePlaybackButton(true, false);
      dom.canvas.focus();
    }
  };

  window.onResonantiaRestartRequested = async () => {
    state.pendingPostRunModal = false;
    if (!state.demoStarted) {
      return;
    }
    try {
      audioEngine.stop();
      if (
        state.godotReady &&
        window.ResonantiaBridge &&
        typeof window.ResonantiaBridge.syncExternalClock === "function"
      ) {
        window.ResonantiaBridge.syncExternalClock(0, true, audioEngine.getDurationSec());
      }
      await audioEngine.ensureContext();
      await audioEngine.play({ loop: state.activeTrackLoop, offsetSec: 0 });
      updatePlaybackButton(true, false);
      startExternalClockSyncLoop();
      dom.canvas.focus();
    } catch (err) {
      console.warn("[RESONANTIA] Falha ao reiniciar audio Web:", err);
    }
  };

  window.onResonantiaTrackFinished = (runSummaryJson) => {
    const summary = safeParseJson(runSummaryJson);
    if (!summary) {
      return;
    }
    state.lastRunSummary = summary;
    window.__resonantiaLastRunSummary = summary;
    audioEngine.pause();
    updatePlaybackButton(false, true);

    const activeSha = state.activeTrack?.sha256 || summary.telemetryJson?.trackSha256 || "";
    const localRes = activeSha ? saveLocalBest(activeSha, summary) : { personalBest: false };
    state.lastRunLocalBest = localRes;
    state.pendingPostRunModal = true;
    const tel = summary.telemetryJson || {};
    const rank = tel.rank || "C";
    const score = Number(summary.score || 0);
    const acc = Number(summary.accuracy || 0).toFixed(1);
    const pbSuffix = localRes.personalBest ? " • NOVO RECORDE PESSOAL!" : "";
    setEngineHint(
      `Partida encerrada · Rank ${rank} · Score ${score} · Precisão ${acc}%${pbSuffix}`,
      tel.outcome === "DEFEATED" ? "is-error" : "is-ready"
    );
  };

  window.onResonantiaRunSummaryClosed = (runSummaryJson) => {
    const summary = safeParseJson(runSummaryJson) || state.lastRunSummary;
    if (!summary || !state.pendingPostRunModal) {
      return;
    }
    state.pendingPostRunModal = false;
    const activeSha = state.activeTrack?.sha256 || summary.telemetryJson?.trackSha256 || "";
    const localRes = state.lastRunLocalBest || (activeSha ? { personalBest: false } : { personalBest: false });
    if (state.leaderboardController && typeof state.leaderboardController.openPostRun === "function") {
      void state.leaderboardController.openPostRun({
        track: state.activeTrack,
        runSummary: summary,
        localBestResult: localRes,
      });
    }
  };

  window.onResonantiaExitRequested = () => {
    state.pendingPostRunModal = false;
    stopExternalClockSyncLoop();
    audioEngine.stop();
    state.demoStarted = false;
    dom.btnPlayDemo.classList.remove("is-active");
    dom.btnPlayDemoLabel.textContent = "Setlist";
    updatePlaybackButton(false, false);
    setEngineHint("Partida encerrada. Escolha outra música no Setlist ou envie uma nova faixa.", "");
    dom.btnPlayDemo?.focus();
  };
}

async function handlePlayDemoClick() {
  if (!state.godotReady || !window.ResonantiaBridge) {
    setEngineHint("Aguardando inicialização da Godot...", "");
    return;
  }
  if (state.demoCatalogController && state.demoTracks.length > 0) {
    await state.demoCatalogController.open();
  }
}

async function pauseArenaSession() {
  if (!state.demoStarted) {
    return;
  }
  audioEngine.pause();
  if (window.ResonantiaBridge && typeof window.ResonantiaBridge.pausePlayback === "function") {
    window.ResonantiaBridge.pausePlayback();
  }
  updatePlaybackButton(false, true);
}

async function resumeArenaSession() {
  if (!state.demoStarted) {
    return;
  }
  await audioEngine.resume();
  if (window.ResonantiaBridge && typeof window.ResonantiaBridge.resumePlayback === "function") {
    window.ResonantiaBridge.resumePlayback();
  }
  updatePlaybackButton(true, false);
  dom.canvas.focus();
}

async function handleTogglePlaybackClick() {
  if (!state.godotReady || !state.demoStarted || !window.ResonantiaBridge) {
    return;
  }
  if (audioEngine.isPlaying()) {
    await pauseArenaSession();
  } else {
    await resumeArenaSession();
  }
}

function wireControls() {
  dom.btnPlayDemo.addEventListener("click", () => {
    void handlePlayDemoClick();
  });
  dom.btnTogglePlayback.addEventListener("click", () => {
    void handleTogglePlaybackClick();
  });

  // Garante que Espaco nunca role a pagina durante o jogo, mas sempre funcione dentro de modais/inputs HTML
  window.addEventListener("keydown", (event) => {
    if (event.code !== "Space") {
      return;
    }
    if (state.activeModalCount > 0) {
      return;
    }
    const tag = document.activeElement?.tagName;
    if (state.demoStarted && tag !== "INPUT" && tag !== "TEXTAREA" && tag !== "BUTTON") {
      event.preventDefault();
      if (document.activeElement !== dom.canvas) {
        dom.canvas.focus();
      }
    }
  });
}

async function probeFileSize(url) {
  try {
    const res = await fetch(url, { method: "HEAD", cache: "no-store" });
    if (!res.ok) {
      return 0;
    }
    const len = Number.parseInt(res.headers.get("content-length") || "0", 10);
    return Number.isFinite(len) && len > 0 ? len : 0;
  } catch {
    return 0;
  }
}

async function bootGodotEngine() {
  if (!detectWebGL2Support()) {
    showOverlayError(
      "Aceleração Gráfica Indisponível",
      "Ative a aceleração de hardware nas configurações do navegador para abrir a arena."
    );
    return;
  }

  try {
    const probe = await fetch(GODOT_LOADER_SCRIPT, { method: "HEAD", cache: "no-store" });
    if (!probe.ok) {
      showOverlayError(
        "Arena Indisponível",
        "Os arquivos da arena não puderam ser carregados. Recarregue a página em instantes."
      );
      return;
    }
  } catch {
    showOverlayError(
      "Arena Indisponível",
      "Os arquivos da arena não puderam ser carregados. Recarregue a página em instantes."
    );
    return;
  }

  const wasmPath = `${GODOT_EXECUTABLE_BASE}.wasm`;
  const pckPath = `${GODOT_EXECUTABLE_BASE}.pck`;
  const [wasmSize, pckSize] = await Promise.all([
    probeFileSize(wasmPath),
    probeFileSize(pckPath),
  ]);

  await loadScript(GODOT_LOADER_SCRIPT);

  if (typeof window.Engine !== "function") {
    showOverlayError(
      "LOADER GODOT INVÁLIDO",
      "A classe global Engine não foi exposta por web/game-export/resonantia.js."
    );
    return;
  }

  if (typeof window.Engine.getMissingFeatures === "function") {
    const missing = window.Engine.getMissingFeatures({ threads: false });
    if (Array.isArray(missing) && missing.length > 0) {
      showOverlayError(
        "RECURSOS DO NAVEGADOR AUSENTES",
        `Recursos obrigatórios não disponíveis: ${missing.join(", ")}`
      );
      return;
    }
  }

  const fileSizes = {};
  if (wasmSize > 0) {
    fileSizes[wasmPath] = wasmSize;
  }
  if (pckSize > 0) {
    fileSizes[pckPath] = pckSize;
  }

  const engine = new window.Engine({
    executable: GODOT_EXECUTABLE_BASE,
    canvas: dom.canvas,
    canvasResizePolicy: 0,
    focusCanvas: false,
    ensureCrossOriginIsolationHeaders: false,
    emscriptenPoolSize: 8,
    godotPoolSize: 4,
    experimentalVK: false,
    gdextensionLibs: [],
    fileSizes,
    args: [],
    onPrint: (text) => {
      console.info("[Godot]", text);
    },
    onPrintError: (text) => {
      console.error("[Godot Error]", text);
    },
  });

  await engine.startGame({
    onProgress: (current, total) => {
      updateProgress(current, total);
    },
  });
}

async function init() {
  updateModePill();
  updateOffsetBadge();
  registerGlobalCallbacks();
  wireControls();

  state.calibrationController = initCalibrationModal({
    audioEngine,
    getCurrentOffsetMs: () => state.calibrationOffsetMs,
    onApplyOffset: (offsetMs) => {
      const saved = applyCalibrationOffsetToGodot(offsetMs, true);
      setEngineHint(`Calibração salva: ${formatOffsetMs(saved)}.`, "is-ready");
      return saved;
    },
    onOpen: () => onModalOpened(),
    onClose: () => onModalClosed({ resumeIfWasPlaying: true }),
  });

  state.demoCatalogController = initDemoCatalogModal({
    apiClient,
    getTracks: () => state.demoTracks,
    getActiveSha256: () => state.activeTrack?.sha256 || "",
    isApiOnline: () => state.apiOnline,
    onSelectTrack: async (track) => {
      state.wasPlayingBeforeModal = false;
      await selectAndPlayCatalogTrack(track);
    },
    onOpenUpload: () => {
      void state.uploadController?.open();
    },
    onOpen: () => onModalOpened(),
    onClose: (opts) => onModalClosed(opts),
  });

  state.uploadController = initUploadModal({
    apiClient,
    isApiOnline: () => state.apiOnline,
    onOpenDemos: () => {
      void state.demoCatalogController?.open();
    },
    onTrackReady: async (readyPayload) => {
      state.wasPlayingBeforeModal = false;
      if (readyPayload.file) {
        state.uploadedFileMap.set(readyPayload.trackSha256, readyPayload.file);
      }
      const isPending = readyPayload.moderationStatus === "PENDING_REVIEW";
      if (isPending && !readyPayload.file && !readyPayload.audioUrl) {
        setEngineHint(
          `"${readyPayload.title}" foi enviada para aprovação no Setlist.`,
          "is-ready"
        );
        return;
      }
      const badgeText = isPending
        ? "Sessão Local"
        : readyPayload.importSource === "TIKTOK"
          ? "TikTok · Setlist"
          : "Setlist";
      const resolvedAudioUrl = readyPayload.file
        ? ""
        : readyPayload.audioUrl || apiClient.getTrackAudioUrl(readyPayload.trackSha256);
      await launchTrackSession({
        track: {
          id: readyPayload.trackSha256.slice(0, 12),
          sha256: readyPayload.trackSha256,
          title: readyPayload.title,
          artist: readyPayload.artist,
          bpm: readyPayload.chartParsed?.bpm || 120,
          duration_sec: readyPayload.chartParsed?.track?.duration_sec || 0,
          audio_url: resolvedAudioUrl,
          sourceType: "API",
          moderationStatus: readyPayload.moderationStatus || "APPROVED",
          inApi: !isPending,
        },
        chartRawJson: readyPayload.chartRawJson,
        audioUrl: resolvedAudioUrl,
        audioBlob: readyPayload.file || null,
        loop: false,
        cacheBadgeText: badgeText,
        cacheBadgeTone: isPending ? "cyan" : "emerald",
      });
    },
    onOpen: () => onModalOpened(),
    onClose: (opts) => onModalClosed(opts),
  });

  state.leaderboardController = initLeaderboardModal({
    apiClient,
    isApiOnline: () => state.apiOnline,
    getActiveTrack: () => state.activeTrack,
    onOpen: () => onModalOpened(),
    onClose: () => onModalClosed({ resumeIfWasPlaying: true }),
  });

  state.adminController = initAdminModal({
    apiClient,
    isApiOnline: () => state.apiOnline,
    onCatalogMutated: () => {
      void state.demoCatalogController?.refreshApiTracks();
    },
    onPlayAdminTrack: async (item) => {
      state.wasPlayingBeforeModal = false;
      const chartRes = await apiClient.getAdminTrackChart(item.trackSha256);
      const audioUrl = apiClient.getAdminTrackAudioUrl(item.trackSha256);
      await launchTrackSession({
        track: {
          id: item.trackSha256.slice(0, 12),
          sha256: item.trackSha256,
          title: item.title,
          artist: item.artist,
          bpm: chartRes.parsed?.bpm || item.bpm || 120,
          duration_sec: chartRes.parsed?.track?.duration_sec || item.durationSec || 0,
          audio_url: audioUrl,
          sourceType: "ADMIN_REVIEW",
          moderationStatus: item.moderationStatus || "PENDING_REVIEW",
          inApi: false,
        },
        chartRawJson: chartRes.rawJson,
        audioUrl,
        audioBlob: null,
        loop: false,
        cacheBadgeText: "Em Revisão",
        cacheBadgeTone: "cyan",
      });
    },
    onOpen: () => onModalOpened(),
    onClose: (opts) => onModalClosed(opts),
  });

  state.benchmarksController = initBenchmarksModal({
    onOpen: () => onModalOpened(),
    onClose: (opts) => onModalClosed(opts),
  });

  const healthPromise = checkApiHealth();

  try {
    await loadInitialCatalog();
  } catch (err) {
    console.error("[RESONANTIA] Erro ao carregar catálogo CC0:", err);
    showOverlayError("ERRO NO CATÁLOGO DEMO", err.message);
    return;
  }

  try {
    await bootGodotEngine();
  } catch (err) {
    console.error("[RESONANTIA] Erro ao inicializar motor:", err);
    showOverlayError(
      "Falha ao Iniciar a Arena",
      err instanceof Error ? err.message : String(err)
    );
  }

  await healthPromise;
}

window.addEventListener("beforeunload", () => {
  stopExternalClockSyncLoop();
  audioEngine.stopCalibrationMetronome();
  audioEngine.stop();
});

export {
  apiClient,
  audioEngine,
  state as shellState,
  applyCalibrationOffsetToGodot,
  launchTrackSession,
  onModalOpened,
  onModalClosed,
  pauseArenaSession,
  resumeArenaSession,
  selectAndPlayCatalogTrack,
  selectAndPlayCatalogTrack as selectAndPlayDemoTrack,
  setCacheBadge,
  setEngineHint,
};

init();
