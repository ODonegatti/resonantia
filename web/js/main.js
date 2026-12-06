/**
 * RESONANTIA — Web Shell Controller (Sprint 5 / Cards #6-#7)
 * Responsabilidades:
 * 1. Detectar automaticamente modo API ONLINE vs STATIC DEMO via GET /api/health.
 * 2. Carregar o EncounterChart JSON v1 demo e o audio WAV normalizado via Web Audio API.
 * 3. Inicializar o runtime Single-Thread WebGL2 da Godot 4 no <canvas id="godot-canvas">.
 * 4. Orquestrar comunicacao bidirecional v2 via window.ResonantiaBridge:
 *    - Relogio externo de alta precisao (AudioContext.currentTime -> syncExternalClock em rAF)
 *    - Sincronia bidirecional de pausa (Esc / P / PS5 Options <-> AudioEngine)
 *    - Persistencia e aplicacao imediata do offset de calibracao (localStorage)
 *    - Tecla Espaco 100% liberada para o Dash Ritmico na Godot (sem rolar a pagina).
 */

import { ResonantiaAudioEngine } from "./audio-engine.js";
import {
  clampOffsetMs,
  formatOffsetMs,
  loadSavedOffsetMs,
  saveOffsetMs,
} from "./calibration-core.js";
import { initCalibrationModal } from "./calibration-modal.js";

const DEMO_CHART_URL = "./assets/demos/spike-120bpm.chart.json";
const DEMO_AUDIO_URL = "./assets/demos/spike-120bpm.wav";
const GODOT_EXECUTABLE_BASE = "./game-export/resonantia";
const GODOT_LOADER_SCRIPT = `${GODOT_EXECUTABLE_BASE}.js`;
const API_HEALTH_URL = "/api/health";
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
  btnCalibrateAudio: document.getElementById("btn-calibrate-audio"),
  btnTogglePlayback: document.getElementById("btn-toggle-playback"),
  playbackIcon: document.getElementById("playback-icon"),
  playbackLabel: document.getElementById("playback-label"),
  engineHint: document.getElementById("engine-hint"),
  modePill: document.getElementById("mode-pill"),
  modePillText: document.getElementById("mode-pill-text"),
  telemetryTrack: document.getElementById("telemetry-track"),
  telemetryOffset: document.getElementById("telemetry-offset"),
  sectionPill: document.getElementById("section-pill"),
  telemetryBarBeat: document.getElementById("telemetry-bar-beat"),
  telemetrySection: document.getElementById("telemetry-section"),
  telemetryBridge: document.getElementById("telemetry-bridge"),
};

const audioEngine = new ResonantiaAudioEngine();

const state = {
  apiOnline: false,
  godotReady: false,
  demoStarted: false,
  playing: false,
  paused: false,
  bpm: 120,
  chartRawJson: "",
  chartMeta: null,
  calibrationOffsetMs: loadSavedOffsetMs(),
  calibrationModalOpen: false,
  syncRafId: null,
  calibrationController: null,
};

function setBridgeBadge(label, statusKey) {
  dom.telemetryBridge.textContent = `JSBRIDGE: ${label}`;
  dom.telemetryBridge.dataset.state = statusKey;
}

function setEngineHint(message, variant = "") {
  dom.engineHint.textContent = message;
  dom.engineHint.classList.remove("is-ready", "is-error");
  if (variant) {
    dom.engineHint.classList.add(variant);
  }
}

function updateOffsetBadge() {
  if (dom.telemetryOffset) {
    dom.telemetryOffset.textContent = `OFFSET: ${formatOffsetMs(state.calibrationOffsetMs)}`;
  }
}

function updateModePill() {
  const modeLabel = state.apiOnline ? "API ONLINE" : "STATIC DEMO";
  const bpmRounded = Math.round(state.bpm || 120);
  dom.modePill.dataset.mode = state.apiOnline ? "api" : "static";
  dom.modePillText.textContent = `${bpmRounded} BPM // WEBGL2 • ${modeLabel}`;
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
    dom.playbackLabel.textContent = "PAUSE";
  } else {
    dom.playbackIcon.innerHTML = "&#9654;";
    dom.playbackLabel.textContent = state.demoStarted ? "RESUME" : "PLAY";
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
      // RhythmClock interpola com precisao de microssegundos entre syncs (ate 80ms);
      // limitar JS->WASM para ~25 Hz (40ms) elimina 60-80% do overhead da ponte sem qualquer drift!
      if (playingNow !== lastPlaying || (nowMs - lastSyncMs) >= 40) {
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
    const nextTitle = String(snapshot.track_title).toUpperCase();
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
  const nextBarText = `BAR ${bar}.${beatInBar}`;
  if (dom.telemetryBarBeat.textContent !== nextBarText) {
    dom.telemetryBarBeat.textContent = nextBarText;
  }

  const validSections = new Set(["CALM", "BUILDUP", "DROP", "COOLDOWN"]);
  const sectionName = validSections.has(snapshot.section) ? snapshot.section : "CALM";
  if (dom.sectionPill.dataset.section !== sectionName) {
    dom.sectionPill.dataset.section = sectionName;
  }
  const nextSecText = `SECTION: ${sectionName}`;
  if (dom.telemetrySection.textContent !== nextSecText) {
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
  const controller = new AbortController();
  const timerId = window.setTimeout(() => controller.abort(), API_HEALTH_TIMEOUT_MS);

  try {
    const response = await fetch(API_HEALTH_URL, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
      signal: controller.signal,
    });
    if (response.ok) {
      const payload = await response.json();
      state.apiOnline = payload && payload.status === "UP";
    } else {
      state.apiOnline = false;
    }
  } catch {
    state.apiOnline = false;
  } finally {
    window.clearTimeout(timerId);
    updateModePill();
  }
}

async function loadDemoChartFixture() {
  const response = await fetch(DEMO_CHART_URL, { cache: "no-store" });
  if (!response.ok) {
    throw new Error(`Fixture ${DEMO_CHART_URL} retornou HTTP ${response.status}.`);
  }

  const rawText = await response.text();
  const parsed = JSON.parse(rawText);
  if (parsed.schema_version !== "1.0" || !Array.isArray(parsed.beats) || parsed.beats.length === 0) {
    throw new Error("Fixture EncounterChart JSON v1 inválido.");
  }

  state.chartRawJson = rawText;
  state.chartMeta = parsed;
  if (parsed.track && parsed.track.title) {
    dom.telemetryTrack.textContent = String(parsed.track.title).toUpperCase();
  }
  if (typeof parsed.bpm === "number") {
    state.bpm = parsed.bpm;
    updateModePill();
  }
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

function registerGlobalCallbacks() {
  window.onResonantiaGodotReady = () => {
    state.godotReady = true;
    hideOverlay();
    dom.btnPlayDemo.disabled = false;
    if (dom.btnCalibrateAudio) {
      dom.btnCalibrateAudio.disabled = false;
    }
    setBridgeBadge("READY", "ready");
    setEngineHint(
      `Clique em PLAY DEMO para iniciar (offset ${formatOffsetMs(state.calibrationOffsetMs)}).`,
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
      setEngineHint(`Erro JSBridge: ${result.error || "payload rejeitado"}`, "is-error");
      return;
    }
    if (result.action === "loadChartAndStart" || result.action === "loadChart") {
      setBridgeBadge("OK", "ok");
      setEngineHint(
        `Web Audio ativo (${result.beats_count} beats · offset ${formatOffsetMs(state.calibrationOffsetMs)}).`,
        "is-ready"
      );
    }
    if (result.telemetry) {
      applyTelemetry(result.telemetry);
    }
  };

  // Sincronia bidirecional de pausa iniciada dentro da Godot (Esc / P / PS5 Options / menu de pausa)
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
    if (!state.demoStarted) {
      return;
    }
    try {
      // Zera o relogio imediatamente de forma sincrona para impedir que o rAF envie o tempo antigo da run anterior
      audioEngine.stop();
      if (
        state.godotReady &&
        window.ResonantiaBridge &&
        typeof window.ResonantiaBridge.syncExternalClock === "function"
      ) {
        window.ResonantiaBridge.syncExternalClock(0, true, audioEngine.getDurationSec());
      }
      await audioEngine.ensureContext();
      await audioEngine.play({ loop: true, offsetSec: 0 });
      updatePlaybackButton(true, false);
      startExternalClockSyncLoop();
      dom.canvas.focus();
    } catch (err) {
      console.warn("[RESONANTIA] Falha ao reiniciar audio Web:", err);
    }
  };

  window.onResonantiaTrackFinished = (runSummaryJson) => {
    const summary = safeParseJson(runSummaryJson);
    if (summary) {
      window.__resonantiaLastRunSummary = summary;
      audioEngine.pause();
      updatePlaybackButton(false, true);
      const tel = summary.telemetryJson || {};
      const rank = tel.rank || "C";
      const score = Number(summary.score || 0);
      const acc = Number(summary.accuracy || 0).toFixed(1);
      setEngineHint(
        `Run finalizada · Rank ${rank} · Score ${score} · Acc ${acc}% (payload SubmitRunRequest pronto).`,
        tel.outcome === "DEFEATED" ? "is-error" : "is-ready"
      );
      console.info("[RESONANTIA] Run finalizada (pronta para POST /runs):", summary);
    }
  };
}

async function handlePlayDemoClick() {
  if (!state.godotReady || !window.ResonantiaBridge) {
    setEngineHint("Aguardando inicialização da Godot...", "");
    return;
  }
  if (!state.chartRawJson) {
    setEngineHint("Chart demo indisponível.", "is-error");
    return;
  }

  dom.btnPlayDemo.disabled = true;
  setEngineHint("Carregando e normalizando trilha via Web Audio API...", "");

  try {
    await audioEngine.ensureContext();
    await audioEngine.loadAudioUrl(DEMO_AUDIO_URL);

    if (typeof window.ResonantiaBridge.setExternalClockMode === "function") {
      window.ResonantiaBridge.setExternalClockMode(true);
    }
    applyCalibrationOffsetToGodot(state.calibrationOffsetMs, false);

    window.ResonantiaBridge.loadChartAndStart(state.chartRawJson);
    const syncResult = safeParseJson(window.ResonantiaBridge.lastResultJson);

    if (syncResult && syncResult.ok) {
      await audioEngine.play({ loop: true, offsetSec: 0 });
      state.demoStarted = true;
      dom.btnPlayDemo.classList.add("is-active");
      dom.btnPlayDemoLabel.textContent = "RESTART DEMO";
      updatePlaybackButton(true, false);
      startExternalClockSyncLoop();
      dom.canvas.focus();
    } else {
      setBridgeBadge("ERR", "error");
      setEngineHint(
        `Falha ao carregar chart na Godot: ${syncResult?.error || "sem resposta da bridge"}`,
        "is-error"
      );
    }
  } catch (err) {
    console.error("[RESONANTIA] Erro ao iniciar Web Audio:", err);
    setEngineHint(
      `Erro no Web Audio: ${err instanceof Error ? err.message : String(err)}`,
      "is-error"
    );
  } finally {
    dom.btnPlayDemo.disabled = false;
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

  // Garante que Espaco NUNCA role a pagina nem reative botoes HTML quando o jogo esta em curso,
  // mantendo a tecla 100% livre para o Dash Ritmico da Godot (e para o tap no modal de calibracao).
  window.addEventListener("keydown", (event) => {
    if (event.code !== "Space") {
      return;
    }
    if (state.calibrationModalOpen) {
      return;
    }
    const tag = document.activeElement?.tagName;
    if (state.demoStarted && tag !== "INPUT" && tag !== "TEXTAREA") {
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
      "WEBGL2 INDISPONÍVEL",
      "Ative a aceleração de hardware no navegador (Chrome/Edge) para executar o motor Godot 4."
    );
    return;
  }

  try {
    const probe = await fetch(GODOT_LOADER_SCRIPT, { method: "HEAD", cache: "no-store" });
    if (!probe.ok) {
      showOverlayError(
        "EXPORT WEB NÃO ENCONTRADO",
        "Execute .\\game\\export_web.ps1 na raiz do projeto para gerar web/game-export/resonantia.{js,wasm,pck}."
      );
      return;
    }
  } catch {
    showOverlayError(
      "EXPORT WEB NÃO ENCONTRADO",
      "Execute .\\game\\export_web.ps1 para gerar os artefatos WebGL2 em web/game-export/."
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

  let wasPlayingBeforeCalib = false;
  state.calibrationController = initCalibrationModal({
    audioEngine,
    getCurrentOffsetMs: () => state.calibrationOffsetMs,
    onApplyOffset: (offsetMs) => {
      const saved = applyCalibrationOffsetToGodot(offsetMs, true);
      setEngineHint(`Calibração salva: ${formatOffsetMs(saved)}.`, "is-ready");
      return saved;
    },
    onOpen: async () => {
      state.calibrationModalOpen = true;
      wasPlayingBeforeCalib = audioEngine.isPlaying();
      if (wasPlayingBeforeCalib) {
        await pauseArenaSession();
      }
    },
    onClose: async () => {
      state.calibrationModalOpen = false;
      if (wasPlayingBeforeCalib && state.demoStarted) {
        wasPlayingBeforeCalib = false;
        await resumeArenaSession();
      } else if (state.demoStarted) {
        dom.canvas.focus();
      }
    },
  });

  const healthPromise = checkApiHealth();

  try {
    await loadDemoChartFixture();
  } catch (err) {
    console.error("[RESONANTIA] Erro ao carregar fixture demo:", err);
    showOverlayError("ERRO NO FIXTURE DEMO", err.message);
    return;
  }

  try {
    await bootGodotEngine();
  } catch (err) {
    console.error("[RESONANTIA] Erro ao inicializar Godot WebGL2:", err);
    showOverlayError(
      "FALHA NO BOOT WEBGL2",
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
  audioEngine,
  state as shellState,
  applyCalibrationOffsetToGodot,
  pauseArenaSession,
  resumeArenaSession,
  setEngineHint,
};

init();
