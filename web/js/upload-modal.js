/**
 * RESONANTIA — Modal UPLOAD / TIKTOK (Sprint 7)
 * - Aba 1 (ARQUIVO LOCAL): Drag & Drop / File Picker MP3/WAV/OGG <= 20 MB
 * - Aba 2 (LINK TIKTOK): Extrai áudio MP3 de link público do TikTok via media-extractor (yt-dlp + ffmpeg)
 * - Ambos reutilizam o mesmo pipeline: SHA-256 CACHE HIT (200 OK) ou Stepper SSE ao vivo (202 Accepted)
 * - Toda música analisada fica salva automaticamente no Catálogo Pesquisável (PostgreSQL + /data/uploads).
 */

import { validateTikTokUrl, validateUploadFile } from "./api-client.js";
import {
  deriveDefaultTitle,
  startTikTokImportFlow,
  startTrackUploadFlow,
} from "./upload-flow.js";

export function initUploadModal({
  apiClient,
  isApiOnline,
  onTrackReady,
  onOpenDemos = () => {},
  onOpen = () => {},
  onClose = () => {},
} = {}) {
  const triggerBtn = document.getElementById("btn-upload-track");
  const backdrop = document.getElementById("upload-modal");
  const btnClose = document.getElementById("btn-upload-close");
  const offlineBox = document.getElementById("upload-offline-box");
  const onlineBox = document.getElementById("upload-online-box");
  const btnOfflineDemos = document.getElementById("btn-upload-open-demos");

  const tabFileBtn = document.getElementById("tab-upload-file");
  const tabTikTokBtn = document.getElementById("tab-upload-tiktok");
  const panelFile = document.getElementById("upload-panel-file");
  const panelTikTok = document.getElementById("upload-panel-tiktok");

  const dropzone = document.getElementById("upload-dropzone");
  const fileInput = document.getElementById("upload-file-input");
  const fileInfoEl = document.getElementById("upload-file-info");
  const tiktokUrlInput = document.getElementById("upload-tiktok-url");
  const titleInput = document.getElementById("upload-title-input");
  const artistInput = document.getElementById("upload-artist-input");
  const btnSubmit = document.getElementById("btn-upload-submit");
  const btnLaunch = document.getElementById("btn-upload-launch");

  const cacheHitBanner = document.getElementById("upload-cache-hit-banner");
  const stepperEl = document.getElementById("upload-stepper");
  const statusMsgEl = document.getElementById("upload-status-msg");
  const workerMetaEl = document.getElementById("upload-worker-meta");

  if (!backdrop) {
    return {
      open: () => {},
      close: () => {},
      syncOnlineView: () => {},
      isOpen: () => false,
    };
  }

  let isOpenState = false;
  let activeMode = "FILE"; // "FILE" | "TIKTOK"
  let selectedFile = null;
  let activeFlow = null;
  let readyPayload = null;
  let retryCountdownId = null;

  const stopRetryCountdown = () => {
    if (retryCountdownId !== null) {
      window.clearInterval(retryCountdownId);
      retryCountdownId = null;
    }
  };

  const canSubmitCurrentMode = () => {
    if (activeMode === "TIKTOK") {
      return validateTikTokUrl(tiktokUrlInput?.value || "").valid;
    }
    return Boolean(selectedFile);
  };

  const setStepperPhase = (phase) => {
    if (!stepperEl) {
      return;
    }
    const order = ["UPLOADING", "QUEUED", "PROCESSING", "READY"];
    const normalized = phase === "CACHE_HIT" ? "READY" : phase;
    const activeIdx = order.indexOf(normalized);
    const steps = stepperEl.querySelectorAll("[data-step]");
    steps.forEach((stepEl) => {
      const key = stepEl.dataset.step;
      const idx = order.indexOf(key);
      stepEl.classList.remove("is-active", "is-done", "is-error");
      if (phase === "ERROR" || phase === "FAILED") {
        if (idx === Math.max(0, activeIdx)) {
          stepEl.classList.add("is-error");
        }
        return;
      }
      if (phase === "READY") {
        stepEl.classList.add("is-done");
      } else if (activeIdx >= 0 && idx < activeIdx) {
        stepEl.classList.add("is-done");
      } else if (idx === activeIdx) {
        stepEl.classList.add("is-active");
      }
    });
  };

  const setStatus = (text, tone = "neutral") => {
    if (!statusMsgEl) {
      return;
    }
    statusMsgEl.textContent = text;
    statusMsgEl.dataset.tone = tone;
  };

  const defaultIdleMessage = () =>
    activeMode === "TIKTOK"
      ? "Cole o link de um vídeo público do TikTok (https://www.tiktok.com/... ou https://vm.tiktok.com/...)."
      : "Selecione um arquivo MP3, WAV ou OGG (até 20 MB) para analisar e salvar no Catálogo.";

  const updateSubmitButtonState = () => {
    if (!btnSubmit) {
      return;
    }
    btnSubmit.textContent =
      activeMode === "TIKTOK" ? "EXTRAIR TIKTOK & ANALISAR" : "ANALISAR COM PYTORCH";
    btnSubmit.disabled = Boolean(activeFlow) || !canSubmitCurrentMode();
  };

  const resetProgressUi = () => {
    stopRetryCountdown();
    readyPayload = null;
    if (cacheHitBanner) {
      cacheHitBanner.classList.add("is-hidden");
      cacheHitBanner.textContent = "";
    }
    if (workerMetaEl) {
      workerMetaEl.textContent = "";
      workerMetaEl.classList.add("is-hidden");
    }
    if (btnLaunch) {
      btnLaunch.classList.add("is-hidden");
      btnLaunch.disabled = true;
    }
    setStepperPhase("IDLE");
    setStatus(defaultIdleMessage(), "neutral");
    updateSubmitButtonState();
  };

  const switchMode = (nextMode) => {
    if (activeFlow) {
      return;
    }
    activeMode = nextMode === "TIKTOK" ? "TIKTOK" : "FILE";
    tabFileBtn?.classList.toggle("is-active", activeMode === "FILE");
    tabFileBtn?.setAttribute("aria-selected", activeMode === "FILE" ? "true" : "false");
    tabTikTokBtn?.classList.toggle("is-active", activeMode === "TIKTOK");
    tabTikTokBtn?.setAttribute("aria-selected", activeMode === "TIKTOK" ? "true" : "false");
    panelFile?.classList.toggle("is-hidden", activeMode !== "FILE");
    panelTikTok?.classList.toggle("is-hidden", activeMode !== "TIKTOK");
    resetProgressUi();
    if (activeMode === "TIKTOK") {
      tiktokUrlInput?.focus();
    }
  };

  const applySelectedFile = (file) => {
    resetProgressUi();
    if (!file) {
      selectedFile = null;
      if (fileInfoEl) {
        fileInfoEl.textContent = "Arraste um MP3 / WAV / OGG aqui ou clique para escolher";
      }
      updateSubmitButtonState();
      return;
    }

    const validation = validateUploadFile(file);
    if (!validation.valid) {
      selectedFile = null;
      if (fileInfoEl) {
        fileInfoEl.textContent = file.name;
      }
      updateSubmitButtonState();
      setStatus(validation.error, "error");
      return;
    }

    selectedFile = file;
    const sizeMb = (file.size / (1024 * 1024)).toFixed(2);
    if (fileInfoEl) {
      fileInfoEl.textContent = `${file.name} (${sizeMb} MB)`;
    }
    if (titleInput && !titleInput.value.trim()) {
      titleInput.value = deriveDefaultTitle(file.name);
    }
    updateSubmitButtonState();
    setStatus("Arquivo validado. Clique em ANALISAR COM PYTORCH para enviar e salvar no catálogo.", "neutral");
  };

  const handleFlowStateChange = (ev) => {
    setStepperPhase(ev.phase);
    if (ev.phase === "UPLOADING" || ev.phase === "QUEUED" || ev.phase === "PROCESSING") {
      setStatus(ev.message, "active");
      if (workerMetaEl && ev.workerId) {
        workerMetaEl.textContent = `WORKER: ${ev.workerId} // JOB: ${(ev.jobId || "").slice(0, 8)}…`;
        workerMetaEl.classList.remove("is-hidden");
      }
    } else if (ev.phase === "CACHE_HIT") {
      setStatus(ev.message, "ready");
      if (cacheHitBanner) {
        cacheHitBanner.textContent = `⚡ SHA-256 CACHE HIT (${ev.uploadElapsedMs} ms) — DEDUPLICAÇÃO INSTANTÂNEA`;
        cacheHitBanner.classList.remove("is-hidden");
      }
    } else if (ev.phase === "READY") {
      readyPayload = {
        ...ev,
        file: activeMode === "FILE" ? selectedFile : null,
        importSource: activeMode,
      };
      setStatus(ev.message, "ready");
      if (cacheHitBanner && (ev.cacheHit || ev.deduplicated)) {
        cacheHitBanner.textContent = ev.cacheHit
          ? `⚡ SHA-256 CACHE HIT (${ev.uploadElapsedMs} ms) • X-Cache: ${ev.chartCacheStatus}`
          : `⚡ DEDUP SHA-256 (${ev.uploadElapsedMs} ms) • X-Cache: ${ev.chartCacheStatus}`;
        cacheHitBanner.classList.remove("is-hidden");
      }
      if (workerMetaEl) {
        const bpm = Math.round(ev.chartParsed?.bpm || 120);
        const beats = ev.chartParsed?.beats?.length || 0;
        const events = ev.chartParsed?.events?.length || 0;
        const workerPart = ev.workerId
          ? `${ev.workerId} (${ev.processingMs} ms)`
          : `CACHE (${ev.uploadElapsedMs} ms)`;
        workerMetaEl.textContent = `${workerPart} • ${bpm} BPM • ${beats} BEATS • ${events} EVENTOS • SALVA NO CATÁLOGO`;
        workerMetaEl.classList.remove("is-hidden");
      }
      if (btnLaunch) {
        btnLaunch.classList.remove("is-hidden");
        btnLaunch.disabled = false;
      }
      if (btnSubmit) {
        btnSubmit.disabled = false;
      }
    } else if (ev.phase === "ERROR" || ev.phase === "FAILED") {
      setStatus(ev.message, "error");
      if (btnSubmit) {
        btnSubmit.disabled = false;
      }
      if (ev.status === 429 && Number.isFinite(ev.retryAfterSec) && ev.retryAfterSec > 0) {
        let remaining = ev.retryAfterSec;
        if (btnSubmit) {
          btnSubmit.disabled = true;
        }
        setStatus(`Rate limit atingido (429). Nova tentativa liberada em ${remaining}s...`, "error");
        retryCountdownId = window.setInterval(() => {
          remaining -= 1;
          if (remaining <= 0) {
            stopRetryCountdown();
            updateSubmitButtonState();
            setStatus("Janela de rate limit renovada. Você pode tentar novamente.", "neutral");
          } else {
            setStatus(`Rate limit atingido (429). Nova tentativa liberada em ${remaining}s...`, "error");
          }
        }, 1000);
      }
    }
  };

  const handleSubmitClick = async () => {
    if (!apiClient || !canSubmitCurrentMode()) {
      return;
    }
    if (activeFlow) {
      activeFlow.cancel();
      activeFlow = null;
    }
    resetProgressUi();
    if (btnSubmit) {
      btnSubmit.disabled = true;
    }

    if (activeMode === "TIKTOK") {
      activeFlow = startTikTokImportFlow({
        apiClient,
        url: tiktokUrlInput?.value || "",
        title: titleInput?.value || "",
        artist: artistInput?.value || "",
        onStateChange: handleFlowStateChange,
      });
    } else {
      activeFlow = startTrackUploadFlow({
        apiClient,
        file: selectedFile,
        title: titleInput?.value || "",
        artist: artistInput?.value || "",
        onStateChange: handleFlowStateChange,
      });
    }

    try {
      await activeFlow.promise;
    } catch {
      // Estado de erro já renderizado via handleFlowStateChange
    } finally {
      activeFlow = null;
      if (retryCountdownId === null) {
        updateSubmitButtonState();
      }
    }
  };

  const syncOnlineView = () => {
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    offlineBox?.classList.toggle("is-hidden", online);
    onlineBox?.classList.toggle("is-hidden", !online);
  };

  const open = async (initialMode = null) => {
    if (isOpenState) {
      return;
    }
    isOpenState = true;
    syncOnlineView();
    if (initialMode === "TIKTOK" || initialMode === "FILE") {
      activeMode = initialMode;
    }
    tabFileBtn?.classList.toggle("is-active", activeMode === "FILE");
    tabTikTokBtn?.classList.toggle("is-active", activeMode === "TIKTOK");
    panelFile?.classList.toggle("is-hidden", activeMode !== "FILE");
    panelTikTok?.classList.toggle("is-hidden", activeMode !== "TIKTOK");
    if (!readyPayload) {
      resetProgressUi();
    }
    backdrop.classList.remove("is-hidden");
    backdrop.setAttribute("aria-hidden", "false");
    await onOpen();
  };

  const close = async ({ resumeIfWasPlaying = true } = {}) => {
    if (!isOpenState) {
      return;
    }
    if (activeFlow) {
      activeFlow.cancel();
      activeFlow = null;
    }
    stopRetryCountdown();
    isOpenState = false;
    backdrop.classList.add("is-hidden");
    backdrop.setAttribute("aria-hidden", "true");
    await onClose({ resumeIfWasPlaying });
  };

  triggerBtn?.addEventListener("click", () => {
    void open();
  });
  btnClose?.addEventListener("click", () => {
    void close();
  });
  backdrop.addEventListener("click", (event) => {
    if (event.target === backdrop) {
      void close();
    }
  });
  btnOfflineDemos?.addEventListener("click", async () => {
    await close({ resumeIfWasPlaying: false });
    onOpenDemos();
  });

  tabFileBtn?.addEventListener("click", () => switchMode("FILE"));
  tabTikTokBtn?.addEventListener("click", () => switchMode("TIKTOK"));

  tiktokUrlInput?.addEventListener("input", () => {
    const raw = tiktokUrlInput.value.trim();
    if (!raw) {
      setStatus(defaultIdleMessage(), "neutral");
    } else {
      const check = validateTikTokUrl(raw);
      if (!check.valid) {
        setStatus(check.error, "error");
      } else {
        setStatus("Link oficial do TikTok validado. Clique em EXTRAIR TIKTOK & ANALISAR.", "neutral");
      }
    }
    updateSubmitButtonState();
  });

  tiktokUrlInput?.addEventListener("keydown", (event) => {
    if (event.code === "Enter" && canSubmitCurrentMode()) {
      event.preventDefault();
      void handleSubmitClick();
    }
  });

  dropzone?.addEventListener("click", () => {
    fileInput?.click();
  });
  dropzone?.addEventListener("dragover", (event) => {
    event.preventDefault();
    dropzone.classList.add("is-dragover");
  });
  dropzone?.addEventListener("dragleave", () => {
    dropzone.classList.remove("is-dragover");
  });
  dropzone?.addEventListener("drop", (event) => {
    event.preventDefault();
    dropzone.classList.remove("is-dragover");
    const file = event.dataTransfer?.files?.[0] || null;
    applySelectedFile(file);
  });

  fileInput?.addEventListener("change", () => {
    const file = fileInput.files?.[0] || null;
    applySelectedFile(file);
  });

  btnSubmit?.addEventListener("click", () => {
    void handleSubmitClick();
  });

  btnLaunch?.addEventListener("click", async () => {
    if (!readyPayload || typeof onTrackReady !== "function") {
      return;
    }
    const payload = readyPayload;
    await close({ resumeIfWasPlaying: false });
    await onTrackReady(payload);
  });

  window.addEventListener("keydown", (event) => {
    if (isOpenState && event.code === "Escape") {
      event.preventDefault();
      void close();
    }
  });

  return {
    open,
    close,
    syncOnlineView,
    isOpen: () => isOpenState,
  };
}
