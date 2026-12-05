/**
 * RESONANTIA — Modal Interativo CALIBRATE AUDIO (Sprint 5 / Card #7)
 * Suporta:
 * - Metrônomo puro 120 BPM via Web Audio API lookahead scheduler (0 ms de jitter)
 * - Tap-to-Beat com 8 amostras usando:
 *     * Mouse/Touch (pointerdown para latencia zero)
 *     * Teclado (Espaco / Enter)
 *     * Controle PS5 DualSense / Gamepad (X [0] ou Quadrado [2] via navigator.getGamepads())
 * - Filtro de outliers + mediana aparada + slider manual [-250 ms, +250 ms] (passo 5 ms)
 * - Persistencia em localStorage ("resonantia.calibrationOffsetMs") e envio live via WebBridge.
 */

import {
  MAX_OFFSET_MS,
  MIN_OFFSET_MS,
  REQUIRED_TAPS,
  clampOffsetMs,
  computeCalibratedOffset,
  computeTapDeltaMs,
  formatOffsetMs,
} from "./calibration-core.js";

const CALIBRATION_BPM = 120;
const MIN_TAP_INTERVAL_MS = 220;

export function initCalibrationModal({
  audioEngine,
  getCurrentOffsetMs,
  onApplyOffset,
  onOpen,
  onClose,
}) {
  const modal = document.getElementById("calibration-modal");
  const btnOpen = document.getElementById("btn-calibrate-audio");
  const btnClose = document.getElementById("btn-calib-close");
  const btnStartStop = document.getElementById("btn-calib-toggle-test");
  const btnTapPad = document.getElementById("btn-calib-tap-pad");
  const pulseRing = document.getElementById("calib-pulse-ring");
  const tapCounter = document.getElementById("calib-tap-counter");
  const tapFeedback = document.getElementById("calib-tap-feedback");
  const tapGemsContainer = document.getElementById("calib-tap-gems");
  const gamepadBadge = document.getElementById("calib-gamepad-badge");
  const slider = document.getElementById("calib-offset-slider");
  const offsetValueLabel = document.getElementById("calib-offset-value");
  const summaryLabel = document.getElementById("calib-summary");
  const btnReset = document.getElementById("btn-calib-reset");
  const btnApply = document.getElementById("btn-calib-apply");

  if (!modal || !btnOpen) {
    return null;
  }

  let isOpen = false;
  let isTesting = false;
  let draftOffsetMs = clampOffsetMs(getCurrentOffsetMs());
  let tapDeltas = [];
  let lastTapPerfMs = 0;
  let rafId = null;
  let prevGamepadTapPressed = false;
  let flashTimer = 0;

  function renderGems() {
    if (!tapGemsContainer) {
      return;
    }
    tapGemsContainer.innerHTML = "";
    for (let i = 0; i < REQUIRED_TAPS; i += 1) {
      const gem = document.createElement("span");
      gem.className = "calib-gem";
      if (i < tapDeltas.length) {
        const absDelta = Math.abs(tapDeltas[i]);
        gem.classList.add("is-filled");
        if (absDelta <= 45) {
          gem.classList.add("is-perfect");
        } else if (absDelta <= 90) {
          gem.classList.add("is-great");
        } else {
          gem.classList.add("is-off");
        }
        gem.title = `Toque ${i + 1}: ${tapDeltas[i] >= 0 ? "+" : ""}${Math.round(tapDeltas[i])} ms`;
      }
      tapGemsContainer.appendChild(gem);
    }
  }

  function updateSliderDisplay(msValue) {
    draftOffsetMs = clampOffsetMs(msValue);
    if (slider) {
      slider.value = String(draftOffsetMs);
    }
    if (offsetValueLabel) {
      offsetValueLabel.textContent = formatOffsetMs(draftOffsetMs);
    }
  }

  function updateGamepadStatus() {
    if (!gamepadBadge) {
      return null;
    }
    const pads = typeof navigator.getGamepads === "function" ? navigator.getGamepads() : [];
    let activePad = null;
    if (pads) {
      for (const pad of pads) {
        if (pad && pad.connected) {
          activePad = pad;
          break;
        }
      }
    }
    if (activePad) {
      gamepadBadge.textContent = `CONTROLE DETECTADO: ${activePad.id.slice(0, 32)} (X / Quadrado)`;
      gamepadBadge.dataset.connected = "true";
    } else {
      gamepadBadge.textContent = "ENTRADA: TECLADO (ESPAÇO) • CLIQUE • PS5 (X / QUADRADO)";
      gamepadBadge.dataset.connected = "false";
    }
    return activePad;
  }

  function finishCalibrationTest() {
    isTesting = false;
    audioEngine.stopCalibrationMetronome();
    if (btnStartStop) {
      btnStartStop.textContent = "RECOMEÇAR TESTE (8 BEATS)";
    }
    if (btnTapPad) {
      btnTapPad.disabled = true;
      btnTapPad.classList.remove("is-live");
    }

    const stats = computeCalibratedOffset(tapDeltas);
    // Arredonda para multiplo de 5ms no slider para conforto visual mantendo precisao
    const snapped = clampOffsetMs(Math.round(stats.offsetMs / 5) * 5);
    updateSliderDisplay(snapped);

    if (summaryLabel) {
      summaryLabel.textContent =
        `Mediana medida: ${stats.medianTapDeltaMs >= 0 ? "+" : ""}${stats.medianTapDeltaMs} ms `
        + `(${stats.discardedCount} outlier${stats.discardedCount === 1 ? "" : "s"} descartado${stats.discardedCount === 1 ? "" : "s"}, dispersão ${stats.spreadMs} ms) `
        + `→ Offset sugerido: ${formatOffsetMs(snapped)}`;
    }
    if (tapFeedback) {
      tapFeedback.textContent = "CALIBRAÇÃO CONCLUÍDA — AJUSTE NO SLIDER OU CLIQUE EM APLICAR";
      tapFeedback.dataset.tone = "ok";
    }
  }

  function registerTap(sourceLabel) {
    if (!isOpen || !isTesting) {
      return;
    }
    const nowPerf = performance.now();
    if (nowPerf - lastTapPerfMs < MIN_TAP_INTERVAL_MS) {
      return;
    }
    const elapsedSec = audioEngine.getCalibrationElapsedSec();
    if (elapsedSec < 0.25) {
      if (tapFeedback) {
        tapFeedback.textContent = "AGUARDE A PRIMEIRA BATIDA E SIGA O PULSO...";
        tapFeedback.dataset.tone = "neutral";
      }
      return;
    }

    lastTapPerfMs = nowPerf;
    const deltaMs = computeTapDeltaMs(elapsedSec, CALIBRATION_BPM);
    tapDeltas.push(deltaMs);
    flashTimer = 1.0;

    if (tapCounter) {
      tapCounter.textContent = `${tapDeltas.length} / ${REQUIRED_TAPS} BEATS`;
    }
    if (tapFeedback) {
      const sign = deltaMs >= 0 ? "+" : "";
      const absMs = Math.abs(deltaMs);
      const tone = absMs <= 45 ? "ok" : absMs <= 90 ? "warn" : "err";
      tapFeedback.textContent = `[${sourceLabel}] ${sign}${Math.round(deltaMs)} ms`;
      tapFeedback.dataset.tone = tone;
    }
    renderGems();

    if (tapDeltas.length >= REQUIRED_TAPS) {
      finishCalibrationTest();
    }
  }

  async function startCalibrationTest() {
    tapDeltas = [];
    lastTapPerfMs = 0;
    renderGems();
    if (tapCounter) {
      tapCounter.textContent = `0 / ${REQUIRED_TAPS} BEATS`;
    }
    if (tapFeedback) {
      tapFeedback.textContent = "OUÇA O PULSO 120 BPM E BATA JUNTO (ESPAÇO / CLIQUE / PS5 X)";
      tapFeedback.dataset.tone = "neutral";
    }
    if (summaryLabel) {
      summaryLabel.textContent = "Coletando 8 batidas para calcular a mediana sem outliers...";
    }

    await audioEngine.startCalibrationMetronome(CALIBRATION_BPM);
    isTesting = true;
    if (btnStartStop) {
      btnStartStop.textContent = "PARAR METRÔNOMO";
    }
    if (btnTapPad) {
      btnTapPad.disabled = false;
      btnTapPad.classList.add("is-live");
    }
  }

  function stopCalibrationTest() {
    isTesting = false;
    audioEngine.stopCalibrationMetronome();
    if (btnStartStop) {
      btnStartStop.textContent = "INICIAR TESTE (8 BEATS)";
    }
    if (btnTapPad) {
      btnTapPad.disabled = true;
      btnTapPad.classList.remove("is-live");
    }
  }

  function loopVisualAndGamepad() {
    if (!isOpen) {
      rafId = null;
      return;
    }

    const activePad = updateGamepadStatus();
    if (activePad && isTesting) {
      const btnX = Boolean(activePad.buttons?.[0]?.pressed);
      const btnSquare = Boolean(activePad.buttons?.[2]?.pressed);
      const anyTapPressed = btnX || btnSquare;
      if (anyTapPressed && !prevGamepadTapPressed) {
        registerTap(btnSquare ? "PS5 □" : "PS5 ✕");
      }
      prevGamepadTapPressed = anyTapPressed;
    } else {
      prevGamepadTapPressed = false;
    }

    if (pulseRing) {
      if (isTesting) {
        const elapsed = Math.max(0, audioEngine.getCalibrationElapsedSec());
        const period = 60.0 / CALIBRATION_BPM;
        const phase = (elapsed % period) / period;
        const scale = 1.42 - phase * 0.44;
        const nearBeat = 1.0 - Math.min(phase, 1.0 - phase) * 2.0;
        const opacity = Math.min(1, 0.25 + phase * 0.55 + Math.max(0, nearBeat - 0.7) * 0.8);
        pulseRing.style.transform = `scale(${scale.toFixed(3)})`;
        pulseRing.style.opacity = opacity.toFixed(3);
      } else {
        pulseRing.style.transform = "scale(1.0)";
        pulseRing.style.opacity = "0.28";
      }
    }

    if (btnTapPad && flashTimer > 0) {
      flashTimer = Math.max(0, flashTimer - 0.12);
      btnTapPad.classList.toggle("is-flash", flashTimer > 0.2);
    }

    rafId = window.requestAnimationFrame(loopVisualAndGamepad);
  }

  async function openModal() {
    if (isOpen) {
      return;
    }
    isOpen = true;
    if (typeof onOpen === "function") {
      await onOpen();
    }
    tapDeltas = [];
    renderGems();
    updateSliderDisplay(getCurrentOffsetMs());
    if (tapCounter) {
      tapCounter.textContent = `0 / ${REQUIRED_TAPS} BEATS`;
    }
    if (tapFeedback) {
      tapFeedback.textContent = "Clique em INICIAR TESTE ou ajuste o slider manualmente.";
      tapFeedback.dataset.tone = "neutral";
    }
    if (summaryLabel) {
      summaryLabel.textContent = `Offset atual salvo: ${formatOffsetMs(draftOffsetMs)} (faixa ${MIN_OFFSET_MS} ms a +${MAX_OFFSET_MS} ms).`;
    }
    stopCalibrationTest();
    modal.classList.remove("is-hidden");
    modal.setAttribute("aria-hidden", "false");
    rafId = window.requestAnimationFrame(loopVisualAndGamepad);
  }

  async function closeModal(applied) {
    if (!isOpen) {
      return;
    }
    stopCalibrationTest();
    isOpen = false;
    if (rafId !== null) {
      window.cancelAnimationFrame(rafId);
      rafId = null;
    }
    modal.classList.add("is-hidden");
    modal.setAttribute("aria-hidden", "true");
    if (typeof onClose === "function") {
      await onClose(Boolean(applied));
    }
  }

  btnOpen.addEventListener("click", () => {
    void openModal();
  });

  if (btnClose) {
    btnClose.addEventListener("click", () => {
      void closeModal(false);
    });
  }

  modal.addEventListener("click", (event) => {
    if (event.target === modal) {
      void closeModal(false);
    }
  });

  if (btnStartStop) {
    btnStartStop.addEventListener("click", () => {
      if (isTesting) {
        stopCalibrationTest();
      } else {
        void startCalibrationTest();
      }
    });
  }

  if (btnTapPad) {
    // pointerdown registra no instante exato do toque (evita ~50ms de latencia falsa do evento click)
    btnTapPad.addEventListener("pointerdown", (event) => {
      event.preventDefault();
      registerTap("MOUSE");
    });
  }

  if (slider) {
    slider.min = String(MIN_OFFSET_MS);
    slider.max = String(MAX_OFFSET_MS);
    slider.step = "5";
    slider.addEventListener("input", () => {
      updateSliderDisplay(Number.parseInt(slider.value, 10));
    });
  }

  if (btnReset) {
    btnReset.addEventListener("click", () => {
      updateSliderDisplay(0);
      if (summaryLabel) {
        summaryLabel.textContent = "Offset redefinido para +0 ms (clique em APLICAR & SALVAR para confirmar).";
      }
    });
  }

  if (btnApply) {
    btnApply.addEventListener("click", () => {
      const saved = onApplyOffset(draftOffsetMs);
      updateSliderDisplay(saved);
      void closeModal(true);
    });
  }

  window.addEventListener("keydown", (event) => {
    if (!isOpen) {
      return;
    }
    if (event.code === "Escape") {
      event.preventDefault();
      void closeModal(false);
      return;
    }
    if ((event.code === "Space" || event.code === "Enter") && isTesting) {
      if (document.activeElement === slider) {
        return;
      }
      event.preventDefault();
      registerTap(event.code === "Space" ? "ESPAÇO" : "ENTER");
    }
  });

  return {
    open: openModal,
    close: closeModal,
    isOpen: () => isOpen,
  };
}
