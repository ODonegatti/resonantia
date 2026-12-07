/**
 * RESONANTIA — Catálogo Unificado Pesquisável & Persistência Local Best (Sprint 7)
 * - Unifica faixas salvas no PostgreSQL (GET /api/tracks?q=...) + 5 faixas demo CC0
 * - Permite pesquisar pelo nome da música ou artista em tempo real
 * - Ao selecionar uma música, exibe seu Ranking ao vivo (Redis ZSET / Local Best) e o botão JOGAR
 * - 100% funcional tanto em API ONLINE quanto em STATIC DEMO offline.
 */

import { ApiError } from "./api-client.js";
import { syncDemoTrackToApi } from "./leaderboard-flow.js";

export const DEMO_CATALOG_URL = "./assets/demos/catalog.json";
export const LOCAL_BEST_PREFIX = "resonantia.localBest.";
export const PLAYER_TAG_STORAGE_KEY = "resonantia.playerTag";

const DETAIL_LB_PAGE_SIZE = 10;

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

/**
 * Unifica faixas salvas no PostgreSQL (API) com o catálogo estático CC0 sem duplicar SHA-256.
 * Faixas da API aparecem primeiro (mais recentes no topo), seguidas pelas demos CC0 ainda não sincronizadas.
 */
export function mergeCatalogTracks({ apiItems = [], demoTracks = [] } = {}) {
  const demoBySha = new Map();
  for (const demo of demoTracks) {
    if (demo?.sha256) {
      demoBySha.set(String(demo.sha256).toLowerCase(), demo);
    }
  }

  const merged = [];
  const seenSha = new Set();

  for (const item of apiItems) {
    const sha = String(item.trackSha256 || item.sha256 || "").toLowerCase();
    if (!sha || seenSha.has(sha)) {
      continue;
    }
    seenSha.add(sha);
    const matchingDemo = demoBySha.get(sha) || null;
    merged.push({
      id: matchingDemo?.id || sha.slice(0, 12),
      sha256: sha,
      title: item.title || matchingDemo?.title || "Untitled Track",
      artist: item.artist || matchingDemo?.artist || "Unknown Artist",
      bpm: Number(item.bpm || matchingDemo?.bpm || 120),
      duration_sec: Number(item.durationSec ?? matchingDemo?.duration_sec ?? 0),
      difficulty: matchingDemo?.difficulty || null,
      drop_count: matchingDemo?.drop_count ?? null,
      license: matchingDemo?.license || "LIBRARY",
      audio_url: matchingDemo ? matchingDemo.audio_url : item.audioUrl || `/api/tracks/${sha}/audio`,
      chart_url: matchingDemo ? matchingDemo.chart_url : item.chartUrl || `/api/tracks/${sha}/chart`,
      sourceType: matchingDemo ? "DEMO" : "API",
      inApi: true,
      playersCount: Number(item.playersCount || 0),
      topScore: item.topScore ?? null,
      createdAt: item.createdAt || null,
    });
  }

  for (const demo of demoTracks) {
    const sha = String(demo.sha256 || "").toLowerCase();
    if (sha && seenSha.has(sha)) {
      continue;
    }
    if (sha) {
      seenSha.add(sha);
    }
    merged.push({
      ...demo,
      sha256: sha,
      sourceType: "DEMO",
      inApi: false,
      playersCount: 0,
      topScore: null,
    });
  }

  return merged;
}

export function filterCatalogTracks(tracks, { query = "", filter = "ALL" } = {}) {
  const needle = typeof query === "string" ? query.trim().toLowerCase() : "";
  return (Array.isArray(tracks) ? tracks : []).filter((track) => {
    if (filter === "LIBRARY" && !track.inApi) {
      return false;
    }
    if (filter === "DEMO" && track.sourceType !== "DEMO") {
      return false;
    }
    if (!needle) {
      return true;
    }
    const title = String(track.title || "").toLowerCase();
    const artist = String(track.artist || "").toLowerCase();
    return title.includes(needle) || artist.includes(needle);
  });
}

export function initDemoCatalogModal({
  apiClient = null,
  getTracks,
  getActiveSha256,
  isApiOnline,
  onSelectTrack,
  onOpenUpload = () => {},
  onOpen = () => {},
  onClose = () => {},
} = {}) {
  const backdrop = document.getElementById("demo-catalog-modal");
  const btnClose = document.getElementById("btn-demo-close");
  const btnQuickUpload = document.getElementById("btn-catalog-open-upload");
  const listEl = document.getElementById("demo-catalog-list");
  const modeNoteEl = document.getElementById("demo-catalog-mode-note");
  const searchInput = document.getElementById("catalog-search-input");
  const filterBtns = document.querySelectorAll("[data-catalog-filter]");

  const detailEmptyEl = document.getElementById("catalog-detail-empty");
  const detailContentEl = document.getElementById("catalog-detail-content");
  const detailSourceBadgeEl = document.getElementById("catalog-detail-source");
  const detailTitleEl = document.getElementById("catalog-detail-title");
  const detailArtistEl = document.getElementById("catalog-detail-artist");
  const detailMetaEl = document.getElementById("catalog-detail-meta");
  const detailPlayBtn = document.getElementById("btn-catalog-play-selected");
  const detailPlayLabel = document.getElementById("catalog-play-label");
  const detailCacheEl = document.getElementById("catalog-detail-cache");
  const detailSyncBtn = document.getElementById("btn-catalog-sync-demo");
  const detailLbFeedbackEl = document.getElementById("catalog-detail-lb-feedback");
  const detailStaticBox = document.getElementById("catalog-detail-static");
  const detailStaticBestEl = document.getElementById("catalog-detail-static-best");
  const detailOnlineBox = document.getElementById("catalog-detail-online");
  const detailLbBody = document.getElementById("catalog-detail-lb-body");
  const detailLbPrev = document.getElementById("btn-catalog-lb-prev");
  const detailLbNext = document.getElementById("btn-catalog-lb-next");
  const detailLbPageInfo = document.getElementById("catalog-detail-lb-page");

  if (!backdrop || !listEl) {
    return {
      open: () => {},
      close: () => {},
      render: () => {},
      refreshApiTracks: async () => {},
      isOpen: () => false,
    };
  }

  let isOpenState = false;
  let apiTracks = [];
  let currentFilter = "ALL";
  let currentQuery = "";
  let selectedTrack = null;
  let detailLbPage = 0;
  let detailLbTotalPages = 1;
  let searchDebounceId = null;
  let lbRequestSeq = 0;
  let catalogFetchSeq = 0;

  const getMergedTracks = () => {
    const demoTracks = typeof getTracks === "function" ? getTracks() : [];
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    return mergeCatalogTracks({
      apiItems: online ? apiTracks : [],
      demoTracks,
    });
  };

  const setDetailFeedback = (text, tone = "neutral") => {
    if (!detailLbFeedbackEl) {
      return;
    }
    detailLbFeedbackEl.textContent = text;
    detailLbFeedbackEl.dataset.tone = tone;
    detailLbFeedbackEl.classList.toggle("is-hidden", !text);
  };

  const renderDetailLeaderboard = async (track, page = 0) => {
    if (!track) {
      return;
    }
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    const reqId = ++lbRequestSeq;
    detailSyncBtn?.classList.add("is-hidden");
    setDetailFeedback("", "neutral");

    if (!online || !apiClient) {
      detailOnlineBox?.classList.add("is-hidden");
      detailStaticBox?.classList.remove("is-hidden");
      if (detailCacheEl) {
        detailCacheEl.textContent = "STATIC DEMO // LOCAL STORAGE";
        detailCacheEl.dataset.cache = "STATIC";
        detailCacheEl.classList.remove("is-hidden");
      }
      const best = loadLocalBest(track.sha256);
      if (detailStaticBestEl) {
        detailStaticBestEl.textContent = best
          ? `LOCAL BEST: ${String(best.score).padStart(6, "0")} • RANK ${best.rank} • ACC ${Number(best.accuracy).toFixed(1)}% • COMBO ${best.maxCombo}x`
          : "Nenhum recorde local salvo nesta faixa ainda. Jogue para estrear!";
      }
      return;
    }

    detailStaticBox?.classList.add("is-hidden");
    detailOnlineBox?.classList.remove("is-hidden");
    if (detailLbBody) {
      detailLbBody.innerHTML = `<tr><td colspan="5" class="lb-empty-cell">Consultando ranking...</td></tr>`;
    }

    try {
      const lbRes = await apiClient.getLeaderboard(track.sha256, {
        page,
        size: DETAIL_LB_PAGE_SIZE,
      });
      if (reqId !== lbRequestSeq) {
        return;
      }
      const data = lbRes.data;
      detailLbPage = Number(data.page || 0);
      detailLbTotalPages = Math.max(1, Number(data.totalPages || 1));
      const totalPlayers = Number(data.totalPlayers || 0);
      const entries = Array.isArray(data.entries) ? data.entries : [];

      if (detailCacheEl) {
        detailCacheEl.textContent = `RANKING AO VIVO • X-Cache: ${lbRes.cacheStatus} (${lbRes.elapsedMs} ms)`;
        detailCacheEl.dataset.cache = lbRes.cacheStatus;
        detailCacheEl.classList.remove("is-hidden");
      }
      if (detailLbPageInfo) {
        detailLbPageInfo.textContent = `PÁG ${detailLbPage + 1}/${detailLbTotalPages} • ${totalPlayers} JOGADOR${totalPlayers === 1 ? "" : "ES"}`;
      }
      if (detailLbPrev) {
        detailLbPrev.disabled = detailLbPage <= 0;
      }
      if (detailLbNext) {
        detailLbNext.disabled = detailLbPage + 1 >= detailLbTotalPages;
      }

      if (detailLbBody) {
        detailLbBody.innerHTML = "";
        if (entries.length === 0) {
          detailLbBody.innerHTML = `<tr><td colspan="5" class="lb-empty-cell">Nenhum score registrado ainda. Jogue para ser o #1!</td></tr>`;
        } else {
          const savedTag = loadSavedPlayerTag();
          entries.forEach((entry) => {
            const tr = document.createElement("tr");
            if (savedTag && entry.playerTag === savedTag) {
              tr.classList.add("is-highlight");
            }
            const tdRank = document.createElement("td");
            tdRank.className = "lb-col-rank";
            tdRank.textContent = `#${entry.rank}`;
            const tdPlayer = document.createElement("td");
            tdPlayer.className = "lb-col-player";
            tdPlayer.textContent = entry.playerTag;
            const tdScore = document.createElement("td");
            tdScore.className = "lb-col-score";
            tdScore.textContent = String(entry.score).padStart(6, "0");
            const tdAcc = document.createElement("td");
            tdAcc.textContent = `${Number(entry.accuracy).toFixed(1)}%`;
            const tdCombo = document.createElement("td");
            tdCombo.textContent = `${entry.maxCombo}x`;
            tr.append(tdRank, tdPlayer, tdScore, tdAcc, tdCombo);
            detailLbBody.appendChild(tr);
          });
        }
      }
    } catch (err) {
      if (reqId !== lbRequestSeq) {
        return;
      }
      if (err instanceof ApiError && err.status === 404 && track.sourceType === "DEMO") {
        if (detailCacheEl) {
          detailCacheEl.textContent = "DEMO CC0 LOCAL • RANKING NÃO ATIVADO";
          detailCacheEl.dataset.cache = "STATIC";
          detailCacheEl.classList.remove("is-hidden");
        }
        if (detailLbBody) {
          detailLbBody.innerHTML = `<tr><td colspan="5" class="lb-empty-cell">Esta demo CC0 ainda não foi sincronizada no PostgreSQL local.</td></tr>`;
        }
        if (detailLbPageInfo) {
          detailLbPageInfo.textContent = "0 JOGADORES";
        }
        if (detailLbPrev) detailLbPrev.disabled = true;
        if (detailLbNext) detailLbNext.disabled = true;
        detailSyncBtn?.classList.remove("is-hidden");
        return;
      }
      setDetailFeedback(err instanceof Error ? err.message : "Erro ao carregar ranking.", "error");
    }
  };

  const renderDetailPane = (track) => {
    selectedTrack = track;
    if (!detailContentEl || !detailEmptyEl) {
      return;
    }
    if (!track) {
      detailContentEl.classList.add("is-hidden");
      detailEmptyEl.classList.remove("is-hidden");
      return;
    }

    detailEmptyEl.classList.add("is-hidden");
    detailContentEl.classList.remove("is-hidden");

    const activeSha = typeof getActiveSha256 === "function" ? getActiveSha256() : "";
    if (detailSourceBadgeEl) {
      detailSourceBadgeEl.textContent = track.inApi
        ? track.sourceType === "DEMO"
          ? "CC0 DEMO • SALVA NA API"
          : "BIBLIOTECA • SALVA NA API"
        : "CC0 1.0 • DEMO LOCAL";
      detailSourceBadgeEl.dataset.source = track.inApi ? "api" : "demo";
    }
    if (detailTitleEl) {
      detailTitleEl.textContent = track.title;
    }
    if (detailArtistEl) {
      detailArtistEl.textContent = track.artist;
    }
    if (detailMetaEl) {
      const bpmLabel = `${Math.round(track.bpm || 120)} BPM`;
      const durLabel = formatDurationSec(track.duration_sec);
      const shaShort = track.sha256 ? `SHA ${track.sha256.slice(0, 8)}` : "";
      detailMetaEl.textContent = [bpmLabel, durLabel, shaShort].filter(Boolean).join(" • ");
    }
    if (detailPlayLabel) {
      detailPlayLabel.textContent = activeSha === track.sha256 ? "JOGAR NOVAMENTE" : "JOGAR ESTA MÚSICA";
    }

    void renderDetailLeaderboard(track, 0);
  };

  const renderList = () => {
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    const activeSha = typeof getActiveSha256 === "function" ? getActiveSha256() : "";
    const merged = getMergedTracks();
    const filtered = filterCatalogTracks(merged, {
      query: currentQuery,
      filter: currentFilter,
    });

    if (modeNoteEl) {
      const savedCount = merged.filter((t) => t.inApi).length;
      modeNoteEl.textContent = online
        ? `API ONLINE // ${savedCount} SALVA${savedCount === 1 ? "" : "S"} NO CATÁLOGO + 5 DEMOS CC0 • SELECIONE PARA VER RANKING E JOGAR`
        : "STATIC DEMO // 100% JOGÁVEL OFFLINE • PESQUISE E SELECIONE UMA DAS 5 FAIXAS CC0";
      modeNoteEl.dataset.online = online ? "true" : "false";
    }

    filterBtns.forEach((btn) => {
      const key = btn.dataset.catalogFilter;
      btn.classList.toggle("is-active", key === currentFilter);
      if (key === "LIBRARY") {
        btn.disabled = !online;
      }
    });

    // Mantem selecao valida ou seleciona a faixa ativa / primeira da lista
    const stillExists =
      selectedTrack && filtered.find((t) => t.sha256 === selectedTrack.sha256);
    if (stillExists) {
      selectedTrack = stillExists;
    } else if (filtered.length > 0) {
      selectedTrack =
        filtered.find((t) => activeSha && t.sha256 === activeSha) || filtered[0];
    } else {
      selectedTrack = null;
    }

    listEl.innerHTML = "";
    if (filtered.length === 0) {
      const empty = document.createElement("div");
      empty.className = "catalog-empty-state";
      empty.textContent = currentQuery
        ? `Nenhuma música encontrada para "${currentQuery}".`
        : "Nenhuma música disponível neste filtro. Envie um MP3 ou link do TikTok!";
      listEl.appendChild(empty);
      renderDetailPane(null);
      return;
    }

    filtered.forEach((track, index) => {
      const card = document.createElement("button");
      card.type = "button";
      card.className = "demo-track-card catalog-track-row";
      if (selectedTrack && selectedTrack.sha256 === track.sha256) {
        card.classList.add("is-selected");
      }
      if (activeSha && activeSha === track.sha256) {
        card.classList.add("is-playing-now");
      }

      const best = loadLocalBest(track.sha256);
      const badgeText = track.inApi
        ? track.sourceType === "DEMO"
          ? "CC0 + API"
          : "SALVA"
        : track.difficulty || "CC0";
      const badgeTone = track.inApi ? "API" : track.difficulty || "MEDIUM";
      const statsText = track.inApi
        ? track.playersCount > 0
          ? `${track.playersCount} NO RANKING • TOP ${String(track.topScore || 0).padStart(6, "0")}`
          : "SALVA NO CATÁLOGO • SEM SCORES AINDA"
        : best
          ? `LOCAL BEST: ${String(best.score).padStart(6, "0")} (${best.rank})`
          : "DEMO CC0 PRONTA";

      card.innerHTML = `
        <div class="demo-track-main">
          <div class="demo-track-top">
            <span class="demo-track-index">${String(index + 1).padStart(2, "0")}</span>
            <h3 class="demo-track-title"></h3>
            <span class="demo-diff-pill" data-diff="${badgeTone}">${badgeText}</span>
          </div>
          <p class="demo-track-artist"></p>
          <div class="demo-track-meta">
            <span>${Math.round(track.bpm || 120)} BPM</span>
            <span>&bull;</span>
            <span>${formatDurationSec(track.duration_sec)}</span>
            <span>&bull;</span>
            <span class="catalog-row-stats"></span>
          </div>
        </div>
      `;

      card.querySelector(".demo-track-title").textContent = track.title;
      card.querySelector(".demo-track-artist").textContent = track.artist;
      card.querySelector(".catalog-row-stats").textContent = statsText;

      card.addEventListener("click", () => {
        listEl.querySelectorAll(".catalog-track-row").forEach((el) => el.classList.remove("is-selected"));
        card.classList.add("is-selected");
        renderDetailPane(track);
      });

      card.addEventListener("dblclick", () => {
        void launchSelected(track);
      });

      listEl.appendChild(card);
    });

    renderDetailPane(selectedTrack);
  };

  const refreshApiTracks = async (queryText = currentQuery) => {
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    if (!online || !apiClient || typeof apiClient.listTracks !== "function") {
      apiTracks = [];
      renderList();
      return;
    }
    const reqId = ++catalogFetchSeq;
    try {
      const res = await apiClient.listTracks({ q: queryText, page: 0, size: 50 });
      if (reqId !== catalogFetchSeq) {
        return;
      }
      apiTracks = Array.isArray(res.data?.items) ? res.data.items : [];
    } catch {
      if (reqId !== catalogFetchSeq) {
        return;
      }
      // Mantém última lista em caso de oscilação de rede
    }
    renderList();
  };

  const launchSelected = async (track = selectedTrack) => {
    if (!track || typeof onSelectTrack !== "function") {
      return;
    }
    await close({ resumeIfWasPlaying: false });
    await onSelectTrack(track);
  };

  const open = async () => {
    if (isOpenState) {
      return;
    }
    isOpenState = true;
    backdrop.classList.remove("is-hidden");
    backdrop.setAttribute("aria-hidden", "false");
    renderList();
    await onOpen();
    await refreshApiTracks(currentQuery);
    searchInput?.focus();
  };

  const close = async ({ resumeIfWasPlaying = true } = {}) => {
    if (!isOpenState) {
      return;
    }
    if (searchDebounceId !== null) {
      window.clearTimeout(searchDebounceId);
      searchDebounceId = null;
    }
    isOpenState = false;
    backdrop.classList.add("is-hidden");
    backdrop.setAttribute("aria-hidden", "true");
    await onClose({ resumeIfWasPlaying });
  };

  searchInput?.addEventListener("input", () => {
    currentQuery = searchInput.value || "";
    renderList();
    if (searchDebounceId !== null) {
      window.clearTimeout(searchDebounceId);
    }
    searchDebounceId = window.setTimeout(() => {
      void refreshApiTracks(currentQuery);
    }, 220);
  });

  filterBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      currentFilter = btn.dataset.catalogFilter || "ALL";
      renderList();
    });
  });

  detailPlayBtn?.addEventListener("click", () => {
    void launchSelected(selectedTrack);
  });

  detailLbPrev?.addEventListener("click", () => {
    if (selectedTrack && detailLbPage > 0) {
      void renderDetailLeaderboard(selectedTrack, detailLbPage - 1);
    }
  });

  detailLbNext?.addEventListener("click", () => {
    if (selectedTrack && detailLbPage + 1 < detailLbTotalPages) {
      void renderDetailLeaderboard(selectedTrack, detailLbPage + 1);
    }
  });

  detailSyncBtn?.addEventListener("click", async () => {
    if (!selectedTrack || !apiClient) {
      return;
    }
    detailSyncBtn.disabled = true;
    setDetailFeedback("Sincronizando faixa CC0 na API local...", "active");
    try {
      await syncDemoTrackToApi({
        apiClient,
        track: selectedTrack,
        onStateChange: (ev) => {
          if (ev.message) {
            setDetailFeedback(ev.message, "active");
          }
        },
      });
      setDetailFeedback("Ranking ativado para esta faixa!", "ready");
      await refreshApiTracks(currentQuery);
      await renderDetailLeaderboard(selectedTrack, 0);
    } catch (err) {
      setDetailFeedback(err instanceof Error ? err.message : "Falha ao sincronizar faixa.", "error");
    } finally {
      detailSyncBtn.disabled = false;
    }
  });

  btnQuickUpload?.addEventListener("click", async () => {
    await close({ resumeIfWasPlaying: false });
    onOpenUpload();
  });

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
    render: renderList,
    refreshApiTracks,
    isOpen: () => isOpenState,
  };
}
