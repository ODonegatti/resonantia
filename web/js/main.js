/**
 * RESONANTIA — Web Shell Controller (Sprint 1 / Card #7)
 * Responsabilidades:
 * 1. Detectar automaticamente modo API ONLINE vs STATIC DEMO via GET /api/health.
 * 2. Carregar o EncounterChart JSON v1 demo (spike-120bpm.chart.json).
 * 3. Inicializar o runtime Single-Thread WebGL2 da Godot 4 no <canvas id="godot-canvas">.
 * 4. Orquestrar comunicacao bidirecional via window.ResonantiaBridge (JavaScriptBridge)
 *    respeitando a politica de Autoplay dos navegadores.
 */

const DEMO_CHART_URL = "./assets/demos/spike-120bpm.chart.json";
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
  btnTogglePlayback: document.getElementById("btn-toggle-playback"),
  playbackIcon: document.getElementById("playback-icon"),
  playbackLabel: document.getElementById("playback-label"),
  engineHint: document.getElementById("engine-hint"),
  modePill: document.getElementById("mode-pill"),
  modePillText: document.getElementById("mode-pill-text"),
  telemetryTrack: document.getElementById("telemetry-track"),
  sectionPill: document.getElementById("section-pill"),
  telemetryBarBeat: document.getElementById("telemetry-bar-beat"),
  telemetrySection: document.getElementById("telemetry-section"),
  telemetryBridge: document.getElementById("telemetry-bridge"),
};

const state = {
  apiOnline: false,
  godotReady: false,
  demoStarted: false,
  playing: false,
  bpm: 120,
  chartRawJson: "",
  chartMeta: null,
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

function updatePlaybackButton(isPlaying) {
  state.playing = Boolean(isPlaying);
  dom.btnTogglePlayback.disabled = !state.godotReady || !state.demoStarted;
  if (state.playing) {
    dom.playbackIcon.innerHTML = "&#10074;&#10074;";
    dom.playbackLabel.textContent = "PAUSE";
  } else {
    dom.playbackIcon.innerHTML = "&#9654;";
    dom.playbackLabel.textContent = state.demoStarted ? "RESUME" : "PLAY";
  }
}

function applyTelemetry(snapshot) {
  if (!snapshot || typeof snapshot !== "object") {
    return;
  }

  if (snapshot.track_title) {
    dom.telemetryTrack.textContent = String(snapshot.track_title).toUpperCase();
  }

  if (typeof snapshot.bpm === "number" && snapshot.bpm > 0) {
    state.bpm = snapshot.bpm;
    updateModePill();
  }

  const bar = Number.isFinite(snapshot.bar) ? snapshot.bar : 1;
  const beatInBar = Number.isFinite(snapshot.beat_in_bar) ? snapshot.beat_in_bar : 1;
  dom.telemetryBarBeat.textContent = `BAR ${bar}.${beatInBar}`;

  const validSections = new Set(["CALM", "BUILDUP", "DROP", "COOLDOWN"]);
  const sectionName = validSections.has(snapshot.section) ? snapshot.section : "CALM";
  dom.sectionPill.dataset.section = sectionName;
  dom.telemetrySection.textContent = `SECTION: ${sectionName}`;

  if (snapshot.chart_loaded_via_bridge) {
    setBridgeBadge("OK", "ok");
  }

  updatePlaybackButton(Boolean(snapshot.playing));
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
    setBridgeBadge("READY", "ready");
    setEngineHint("Clique em PLAY DEMO para enviar o chart e iniciar o áudio.", "is-ready");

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
        `Chart v1 carregado (${result.beats_count} beats · ${result.sections_count} seções).`,
        "is-ready"
      );
    }
    if (result.telemetry) {
      applyTelemetry(result.telemetry);
    }
  };
}

function handlePlayDemoClick() {
  if (!state.godotReady || !window.ResonantiaBridge) {
    setEngineHint("Aguardando inicialização da Godot...", "");
    return;
  }
  if (!state.chartRawJson) {
    setEngineHint("Chart demo indisponível.", "is-error");
    return;
  }

  window.ResonantiaBridge.loadChartAndStart(state.chartRawJson);
  const syncResult = safeParseJson(window.ResonantiaBridge.lastResultJson);

  if (syncResult && syncResult.ok) {
    state.demoStarted = true;
    dom.btnPlayDemo.classList.add("is-active");
    dom.btnPlayDemoLabel.textContent = "RESTART DEMO";
    updatePlaybackButton(Boolean(syncResult.playing));
    dom.canvas.focus();
  } else {
    setBridgeBadge("ERR", "error");
    setEngineHint(
      `Falha ao carregar chart na Godot: ${syncResult?.error || "sem resposta da bridge"}`,
      "is-error"
    );
  }
}

function handleTogglePlaybackClick() {
  if (!state.godotReady || !state.demoStarted || !window.ResonantiaBridge) {
    return;
  }
  window.ResonantiaBridge.togglePlayback();
  const syncResult = safeParseJson(window.ResonantiaBridge.lastResultJson);
  if (syncResult && syncResult.ok) {
    updatePlaybackButton(Boolean(syncResult.playing));
  }
  dom.canvas.focus();
}

function wireControls() {
  dom.btnPlayDemo.addEventListener("click", handlePlayDemoClick);
  dom.btnTogglePlayback.addEventListener("click", handleTogglePlaybackClick);

  // Evita que a tecla Espaco role a pagina ou reative botoes HTML quando o demo estiver ativo.
  window.addEventListener("keydown", (event) => {
    if (event.code !== "Space") {
      return;
    }
    if (!state.godotReady || !state.demoStarted) {
      return;
    }
    const activeEl = document.activeElement;
    if (activeEl !== dom.canvas) {
      event.preventDefault();
      handleTogglePlaybackClick();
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
  registerGlobalCallbacks();
  wireControls();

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

init();
