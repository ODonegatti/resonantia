/**
 * RESONANTIA — Matematica e Persistencia da Calibracao de Audio (Sprint 5 / Cards #6-#7)
 * Convencao de sinal alinhada ao RhythmClock (effective_time = raw_time + calibration_offset_sec):
 *   - Se o jogador bate +60ms depois do beat (ex.: atraso de fone Bluetooth),
 *     o offset compensador e -60ms (desloca o relogio para coincidir com o ouvido).
 *   - Intervalo seguro: [-250 ms, +250 ms].
 */

export const CALIBRATION_STORAGE_KEY = "resonantia.calibrationOffsetMs";
export const MIN_OFFSET_MS = -250;
export const MAX_OFFSET_MS = 250;
export const REQUIRED_TAPS = 8;

export function clampOffsetMs(value) {
  const num = Number(value);
  if (!Number.isFinite(num)) {
    return 0;
  }
  return Math.max(MIN_OFFSET_MS, Math.min(MAX_OFFSET_MS, Math.round(num)));
}

export function formatOffsetMs(offsetMs) {
  const clamped = clampOffsetMs(offsetMs);
  return `${clamped >= 0 ? "+" : ""}${clamped} ms`;
}

export function loadSavedOffsetMs(storage = window.localStorage) {
  try {
    if (!storage) {
      return 0;
    }
    const raw = storage.getItem(CALIBRATION_STORAGE_KEY);
    if (raw === null || raw === "") {
      return 0;
    }
    return clampOffsetMs(Number.parseFloat(raw));
  } catch {
    return 0;
  }
}

export function saveOffsetMs(offsetMs, storage = window.localStorage) {
  const clamped = clampOffsetMs(offsetMs);
  try {
    if (storage) {
      storage.setItem(CALIBRATION_STORAGE_KEY, String(clamped));
    }
  } catch {
    // Ignora falha em ambientes com storage bloqueado (modo privado estrito).
  }
  return clamped;
}

/**
 * Calcula o desvio assinado (em ms) de um toque em relacao a batida mais proxima.
 * Retorna valor no intervalo [-beatPeriodMs/2, +beatPeriodMs/2].
 */
export function computeTapDeltaMs(elapsedSec, bpm = 120) {
  const periodSec = 60.0 / Math.max(30, bpm);
  const nearestBeatIndex = Math.round(elapsedSec / periodSec);
  const nearestBeatTimeSec = nearestBeatIndex * periodSec;
  return (elapsedSec - nearestBeatTimeSec) * 1000.0;
}

/**
 * Remove outliers (menor e maior amostra quando ha >= 5 toques + filtro IQR suave)
 * e calcula o offset recomendado em ms (-mediana dos desvios) clampado em [-250, +250].
 */
export function computeCalibratedOffset(tapDeltasMs) {
  if (!Array.isArray(tapDeltasMs) || tapDeltasMs.length === 0) {
    return {
      offsetMs: 0,
      medianTapDeltaMs: 0,
      spreadMs: 0,
      keptCount: 0,
      discardedCount: 0,
    };
  }

  const sorted = tapDeltasMs
    .map((v) => Number(v))
    .filter((v) => Number.isFinite(v))
    .sort((a, b) => a - b);

  if (sorted.length === 0) {
    return {
      offsetMs: 0,
      medianTapDeltaMs: 0,
      spreadMs: 0,
      keptCount: 0,
      discardedCount: 0,
    };
  }

  // Aparamento basico (descarta extremo inferior e superior quando >= 5 amostras)
  let trimmed = sorted.length >= 5 ? sorted.slice(1, sorted.length - 1) : sorted.slice();

  // Filtro IQR adicional para descartar toques acidentais muito fora do padrao
  if (trimmed.length >= 4) {
    const q1 = trimmed[Math.floor(trimmed.length * 0.25)];
    const q3 = trimmed[Math.floor(trimmed.length * 0.75)];
    const iqr = Math.max(12, q3 - q1);
    const lowFence = q1 - 1.5 * iqr;
    const highFence = q3 + 1.5 * iqr;
    const iqrFiltered = trimmed.filter((v) => v >= lowFence && v <= highFence);
    if (iqrFiltered.length >= 2) {
      trimmed = iqrFiltered;
    }
  }

  const mid = Math.floor(trimmed.length / 2);
  const medianTapDeltaMs =
    trimmed.length % 2 === 1
      ? trimmed[mid]
      : (trimmed[mid - 1] + trimmed[mid]) * 0.5;

  const spreadMs = trimmed.length >= 2 ? trimmed[trimmed.length - 1] - trimmed[0] : 0;
  // Inverte o sinal para compensar o atraso percebido no RhythmClock
  const offsetMs = clampOffsetMs(-medianTapDeltaMs);

  return {
    offsetMs,
    medianTapDeltaMs: Math.round(medianTapDeltaMs * 10) / 10,
    spreadMs: Math.round(spreadMs * 10) / 10,
    keptCount: trimmed.length,
    discardedCount: sorted.length - trimmed.length,
  };
}
