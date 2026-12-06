/**
 * RESONANTIA — Catálogo de Faixas CC0 & Persistência Local Best (Sprint 7 / Card #3)
 * - Carrega web/assets/demos/catalog.json (5 faixas CC0 pré-analisadas pela ResonantiaTCN)
 * - Persiste melhor pontuação local em localStorage para o modo STATIC DEMO
 * - Controla o modal Vitral Gótico do Seletor de Demos acionado por PLAY DEMO.
 */

export const DEMO_CATALOG_URL = "./assets/demos/catalog.json";
export const LOCAL_BEST_PREFIX = "resonantia.localBest.";
export const PLAYER_TAG_STORAGE_KEY = "resonantia.playerTag";

export function formatDurationSec(durationSec) {
  const total = Math.max(0, Math.floor(Number(durationSec) || 0));
  const mins = Math.floor(total / 60);
  const secs = total % 60;
  return `${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
}

export function loadSavedPlayerTag(storage = globalThis.localStorage) {
  try {
    const val = storage?.getItem?.(PLAYER_TAG_STORAGE_KEY);
    return typeof val === "string" ? val.trim() : "";
  } catch {
    return "";
  }
}

export function savePlayerTag(tag, storage = globalThis.localStorage) {
  const cleaned = typeof tag === "string" ? tag.trim() : "";
  try {
    if (storage && cleaned) {
      storage.setItem(PLAYER_TAG_STORAGE_KEY, cleaned);
    }
  } catch {
    // Modo privado estrito
  }
  return cleaned;
}

export function loadLocalBest(sha256, storage = globalThis.localStorage) {
  if (!sha256 || !storage) {
    return null;
  }
  try {
    const raw = storage.getItem(`${LOCAL_BEST_PREFIX}${sha256}`);
    if (!raw) {
      return null;
    }
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed.score !== "number") {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

export function saveLocalBest(sha256, runSummary, storage = globalThis.localStorage) {
  if (!sha256 || !runSummary || typeof runSummary !== "object") {
    return { personalBest: false, record: null };
  }
  const score = Math.max(0, Math.round(Number(runSummary.score || 0)));
  const accuracy = Number(Number(runSummary.accuracy || 0).toFixed(2));
  const maxCombo = Math.max(0, Math.round(Number(runSummary.maxCombo || 0)));
  const tel = runSummary.telemetryJson || {};
  const rank = typeof tel.rank === "string" ? tel.rank : "C";
  const outcome = typeof tel.outcome === "string" ? tel.outcome : "VICTORY";

  const prev = loadLocalBest(sha256, storage);
  const isPersonalBest = !prev || score > prev.score;
  const record = isPersonalBest
    ? {
        score,
        accuracy,
        maxCombo,
        rank,
        outcome,
        achievedAt: new Date().toISOString(),
      }
    : prev;

  if (isPersonalBest && storage) {
    try {
      storage.setItem(`${LOCAL_BEST_PREFIX}${sha256}`, JSON.stringify(record));
    } catch {
      // Ignora erro de quota
    }
  }
  return { personalBest: isPersonalBest, record };
}

export async function fetchDemoCatalog({
  catalogUrl = DEMO_CATALOG_URL,
  fetchImpl = (...args) => globalThis.fetch(...args),
} = {}) {
  const response = await fetchImpl(catalogUrl, { cache: "no-store" });
  if (!response.ok) {
    throw new Error(`Catálogo CC0 (${catalogUrl}) retornou HTTP ${response.status}.`);
  }
  const catalog = await response.json();
  if (!catalog || !Array.isArray(catalog.tracks) || catalog.tracks.length === 0) {
    throw new Error("Catálogo CC0 vazio ou inválido.");
  }
  return catalog;
}

export function initDemoCatalogModal({
  getTracks,
  getActiveSha256,
  isApiOnline,
  onSelectTrack,
  onOpen = () => {},
  onClose = () => {},
} = {}) {
  const backdrop = document.getElementById("demo-catalog-modal");
  const btnClose = document.getElementById("btn-demo-close");
  const listEl = document.getElementById("demo-catalog-list");
  const modeNoteEl = document.getElementById("demo-catalog-mode-note");

  if (!backdrop || !listEl) {
    return {
      open: () => {},
      close: () => {},
      render: () => {},
      isOpen: () => false,
    };
  }

  let isOpenState = false;

  const render = () => {
    const tracks = typeof getTracks === "function" ? getTracks() : [];
    const activeSha = typeof getActiveSha256 === "function" ? getActiveSha256() : "";
    const apiOnline = typeof isApiOnline === "function" ? isApiOnline() : false;

    if (modeNoteEl) {
      modeNoteEl.textContent = apiOnline
        ? "API ONLINE // 5 FAIXAS CC0 PRÉ-ANALISADAS PELA TCN + RANKING LIVE DISPONÍVEL"
        : "STATIC DEMO // 100% JOGÁVEL OFFLINE • 5 FAIXAS CC0 ANALISADAS PELA TCN";
      modeNoteEl.dataset.online = apiOnline ? "true" : "false";
    }

    listEl.innerHTML = "";
    tracks.forEach((track, index) => {
      const card = document.createElement("article");
      card.className = "demo-track-card";
      if (activeSha && activeSha === track.sha256) {
        card.classList.add("is-selected");
      }

      const best = loadLocalBest(track.sha256);
      const bestLabel = best
        ? `LOCAL BEST: ${String(best.score).padStart(6, "0")} (RANK ${best.rank})`
        : "SEM REGISTRO LOCAL";
      const dropLabel =
        track.drop_count > 0
          ? `${track.drop_count} DROP${track.drop_count > 1 ? "S" : ""} • SERAFIM`
          : "ARENA RITMICA";

      card.innerHTML = `
        <div class="demo-track-main">
          <div class="demo-track-top">
            <span class="demo-track-index">${String(index + 1).padStart(2, "0")}</span>
            <h3 class="demo-track-title"></h3>
            <span class="demo-diff-pill" data-diff="${track.difficulty || "MEDIUM"}">${track.difficulty || "MEDIUM"}</span>
          </div>
          <p class="demo-track-artist"></p>
          <div class="demo-track-meta">
            <span>${Math.round(track.bpm)} BPM</span>
            <span>&bull;</span>
            <span>${formatDurationSec(track.duration_sec)}</span>
            <span>&bull;</span>
            <span>${dropLabel}</span>
            <span>&bull;</span>
            <span class="demo-cc0-badge">${track.license || "CC0-1.0"}</span>
          </div>
          <p class="demo-track-best">${bestLabel}</p>
        </div>
        <div class="demo-track-actions">
          <button type="button" class="gothic-btn gothic-btn-primary demo-play-btn">
            <span class="btn-label">${activeSha === track.sha256 ? "REINICIAR" : "JOGAR"}</span>
          </button>
        </div>
      `;

      card.querySelector(".demo-track-title").textContent = track.title;
      card.querySelector(".demo-track-artist").textContent = track.artist;

      const playBtn = card.querySelector(".demo-play-btn");
      playBtn.addEventListener("click", () => {
        close();
        if (typeof onSelectTrack === "function") {
          void onSelectTrack(track);
        }
      });

      listEl.appendChild(card);
    });
  };

  const open = async () => {
    if (isOpenState) {
      return;
    }
    isOpenState = true;
    render();
    backdrop.classList.remove("is-hidden");
    backdrop.setAttribute("aria-hidden", "false");
    await onOpen();
  };

  const close = async () => {
    if (!isOpenState) {
      return;
    }
    isOpenState = false;
    backdrop.classList.add("is-hidden");
    backdrop.setAttribute("aria-hidden", "true");
    await onClose();
  };

  btnClose?.addEventListener("click", () => {
    void close();
  });
  backdrop.addEventListener("click", (event) => {
    if (event.target === backdrop) {
      void close();
    }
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
    render,
    isOpen: () => isOpenState,
  };
}
