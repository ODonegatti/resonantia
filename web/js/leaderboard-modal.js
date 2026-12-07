/**
 * RESONANTIA — Modal Pós-Partida & Leaderboard Ao Vivo (Sprint 7 / Card #5)
 * - Sem login/JWT: usa player_tag validado (^[A-Za-z0-9_-]{2,32}$) persistido em localStorage
 * - Em API ONLINE: POST /api/tracks/{sha256}/runs + GET /api/tracks/{sha256}/leaderboard paginado (X-Cache)
 * - Em STATIC DEMO: exibe LOCAL BEST salvo por faixa sem disparar chamadas /api.
 */

import { ApiError, validatePlayerTag } from "./api-client.js";
import { loadLocalBest, loadSavedPlayerTag, savePlayerTag } from "./demo-catalog.js";
import { submitRunAndRefresh, syncDemoTrackToApi } from "./leaderboard-flow.js";

const PAGE_SIZE = 20;

export function initLeaderboardModal({
  apiClient,
  isApiOnline,
  getActiveTrack,
  onOpen = () => {},
  onClose = () => {},
} = {}) {
  const triggerBtn = document.getElementById("btn-open-leaderboard");
  const backdrop = document.getElementById("leaderboard-modal");
  const btnClose = document.getElementById("btn-lb-close");

  const trackTitleEl = document.getElementById("lb-track-title");
  const cachePillEl = document.getElementById("lb-cache-pill");
  const postRunBox = document.getElementById("lb-postrun-box");
  const postRunSummaryEl = document.getElementById("lb-postrun-summary");
  const submitFormBox = document.getElementById("lb-submit-form");
  const playerTagInput = document.getElementById("lb-player-tag");
  const btnSubmitRun = document.getElementById("btn-lb-submit");
  const btnSyncDemo = document.getElementById("btn-lb-sync-demo");
  const feedbackEl = document.getElementById("lb-feedback");

  const staticBox = document.getElementById("lb-static-box");
  const staticBestEl = document.getElementById("lb-static-best");

  const onlineBox = document.getElementById("lb-online-box");
  const tbodyEl = document.getElementById("lb-table-body");
  const pageInfoEl = document.getElementById("lb-page-info");
  const btnPrev = document.getElementById("btn-lb-prev");
  const btnNext = document.getElementById("btn-lb-next");

  if (!backdrop) {
    return {
      open: () => {},
      openPostRun: () => {},
      close: () => {},
      isOpen: () => false,
    };
  }

  let isOpenState = false;
  let currentTrack = null;
  let pendingRunSummary = null;
  let submittedThisRun = false;
  let currentPage = 0;
  let totalPages = 1;
  let highlightTag = "";

  const setFeedback = (text, tone = "neutral") => {
    if (!feedbackEl) {
      return;
    }
    feedbackEl.textContent = text;
    feedbackEl.dataset.tone = tone;
    feedbackEl.classList.toggle("is-hidden", !text);
  };

  const renderPostRunSummary = (summary, localRes = null) => {
    if (!postRunBox || !postRunSummaryEl) {
      return;
    }
    if (!summary) {
      postRunBox.classList.add("is-hidden");
      return;
    }
    const tel = summary.telemetryJson || {};
    const rank = tel.rank || "C";
    const outcome = tel.outcome === "DEFEATED" ? "SHATTERED" : `RANK ${rank}`;
    const score = Number(summary.score || 0);
    const acc = Number(summary.accuracy || 0).toFixed(1);
    const combo = Number(summary.maxCombo || 0);
    const bossBonus = Number(tel.bossShatterBonus || 0);
    const bonusPart = bossBonus > 0 ? ` · Bônus Chefe +${bossBonus}` : "";
    const localPbPart = localRes?.personalBest ? " · Novo Recorde!" : "";
    postRunSummaryEl.textContent = `${outcome} · ${String(score).padStart(6, "0")} pts · Precisão ${acc}% · Combo ${combo}x${bonusPart}${localPbPart}`;
    postRunBox.classList.remove("is-hidden");
  };

  const renderTable = (pageData, cacheStatus = "", _elapsedMs = 0) => {
    if (!tbodyEl) {
      return;
    }
    if (cachePillEl) {
      cachePillEl.textContent = "Ranking Geral";
      cachePillEl.dataset.cache = cacheStatus || "LIVE";
      cachePillEl.classList.remove("is-hidden");
    }

    currentPage = Number(pageData.page || 0);
    totalPages = Math.max(1, Number(pageData.totalPages || 1));
    const totalPlayers = Number(pageData.totalPlayers || 0);
    const entries = Array.isArray(pageData.entries) ? pageData.entries : [];

    if (pageInfoEl) {
      pageInfoEl.textContent = `Página ${currentPage + 1} de ${totalPages} · ${totalPlayers} jogador${totalPlayers === 1 ? "" : "es"}`;
    }
    if (btnPrev) {
      btnPrev.disabled = currentPage <= 0;
    }
    if (btnNext) {
      btnNext.disabled = currentPage + 1 >= totalPages;
    }

    tbodyEl.innerHTML = "";
    if (entries.length === 0) {
      const tr = document.createElement("tr");
      tr.innerHTML = `<td colspan="5" class="lb-empty-cell">Nenhum score registrado ainda nesta faixa. Seja o #1!</td>`;
      tbodyEl.appendChild(tr);
      return;
    }

    entries.forEach((entry) => {
      const tr = document.createElement("tr");
      if (highlightTag && entry.playerTag === highlightTag) {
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
      tbodyEl.appendChild(tr);
    });
  };

  const loadLeaderboardPage = async (page = 0) => {
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    const sha = currentTrack?.sha256 || "";

    btnSyncDemo?.classList.add("is-hidden");

    if (!online) {
      onlineBox?.classList.add("is-hidden");
      submitFormBox?.classList.add("is-hidden");
      staticBox?.classList.remove("is-hidden");
      if (cachePillEl) {
        cachePillEl.textContent = "Recorde Local";
        cachePillEl.dataset.cache = "STATIC";
        cachePillEl.classList.remove("is-hidden");
      }
      const best = sha ? loadLocalBest(sha) : null;
      if (staticBestEl) {
        staticBestEl.textContent = best
          ? `Melhor marca local: ${String(best.score).padStart(6, "0")} · Rank ${best.rank} · Precisão ${Number(best.accuracy).toFixed(1)}% · ${best.maxCombo}x combo`
          : "Nenhum recorde salvo para esta faixa ainda. Conclua uma partida para registrar!";
      }
      return;
    }

    if (currentTrack?.moderationStatus === "PENDING_REVIEW") {
      onlineBox?.classList.add("is-hidden");
      submitFormBox?.classList.add("is-hidden");
      staticBox?.classList.remove("is-hidden");
      if (cachePillEl) {
        cachePillEl.textContent = "Sessão Local · Aguardando Setlist";
        cachePillEl.dataset.cache = "STATIC";
        cachePillEl.classList.remove("is-hidden");
      }
      const best = sha ? loadLocalBest(sha) : null;
      if (staticBestEl) {
        staticBestEl.textContent = best
          ? `Recorde local: ${String(best.score).padStart(6, "0")} · Rank ${best.rank} · Precisão ${Number(best.accuracy).toFixed(1)}%`
          : "Partida jogada na sua sessão local.";
      }
      setFeedback("O placar global abre assim que esta música for aprovada para o Setlist.", "neutral");
      return;
    }

    staticBox?.classList.add("is-hidden");
    onlineBox?.classList.remove("is-hidden");
    if (submitFormBox) {
      submitFormBox.classList.toggle("is-hidden", !pendingRunSummary || submittedThisRun);
    }

    if (!sha) {
      setFeedback("Nenhuma música selecionada.", "neutral");
      return;
    }

    try {
      const lbRes = await apiClient.getLeaderboard(sha, { page, size: PAGE_SIZE });
      renderTable(lbRes.data, lbRes.cacheStatus, lbRes.elapsedMs);
    } catch (err) {
      if (err instanceof ApiError && err.status === 404 && currentTrack?.sourceType === "DEMO") {
        if (tbodyEl) {
          tbodyEl.innerHTML = `<tr><td colspan="5" class="lb-empty-cell">O ranking online desta faixa ainda não foi ativado.</td></tr>`;
        }
        btnSyncDemo?.classList.remove("is-hidden");
        if (btnSubmitRun) {
          btnSubmitRun.disabled = true;
        }
        setFeedback("Ative o ranking online desta música oficial com um clique para enviar seu score.", "neutral");
        return;
      }
      setFeedback(err instanceof Error ? err.message : "Erro ao consultar leaderboard.", "error");
    }
  };

  const handleSyncDemoClick = async () => {
    if (!currentTrack || !btnSyncDemo) {
      return;
    }
    btnSyncDemo.disabled = true;
    setFeedback("Ativando ranking online...", "active");
    try {
      await syncDemoTrackToApi({
        apiClient,
        track: currentTrack,
        onStateChange: (ev) => {
          if (ev.message) {
            setFeedback(ev.message, "active");
          }
        },
      });
      setFeedback("Ranking online ativado!", "ready");
      btnSyncDemo.classList.add("is-hidden");
      if (btnSubmitRun) {
        btnSubmitRun.disabled = false;
      }
      await loadLeaderboardPage(0);
    } catch (err) {
      setFeedback(err instanceof Error ? err.message : "Falha ao sincronizar demo.", "error");
    } finally {
      btnSyncDemo.disabled = false;
    }
  };

  const handleSubmitRunClick = async () => {
    if (!pendingRunSummary || !currentTrack?.sha256 || !playerTagInput || !btnSubmitRun) {
      return;
    }
    const tagVal = playerTagInput.value;
    const tagCheck = validatePlayerTag(tagVal);
    if (!tagCheck.valid) {
      setFeedback(tagCheck.error, "error");
      playerTagInput.focus();
      return;
    }

    savePlayerTag(tagCheck.value);
    highlightTag = tagCheck.value;
    btnSubmitRun.disabled = true;
    setFeedback("Registrando sua pontuação...", "active");

    try {
      const res = await submitRunAndRefresh({
        apiClient,
        sha256: currentTrack.sha256,
        playerTag: tagCheck.value,
        runSummary: pendingRunSummary,
        pageSize: PAGE_SIZE,
      });
      submittedThisRun = true;
      submitFormBox?.classList.add("is-hidden");
      const pbTag = res.submission.personalBest ? " · Novo Recorde Pessoal!" : "";
      setFeedback(
        `Pontuação salva! Posição #${res.submission.rank} · Melhor marca: ${res.submission.bestScore}${pbTag}`,
        "ready"
      );
      renderTable(res.leaderboard, res.cacheStatus, res.elapsedMs);
    } catch (err) {
      setFeedback(err instanceof Error ? err.message : "Falha ao enviar score.", "error");
      btnSubmitRun.disabled = false;
    }
  };

  const openModalInternal = async ({ track, runSummary = null, localBestResult = null } = {}) => {
    currentTrack = track || (typeof getActiveTrack === "function" ? getActiveTrack() : null);
    pendingRunSummary = runSummary;
    submittedThisRun = false;
    setFeedback("", "neutral");

    if (trackTitleEl) {
      trackTitleEl.textContent = currentTrack
        ? `${currentTrack.title} · ${Math.round(currentTrack.bpm || 120)} BPM`
        : "Ranking da Arena";
    }
    if (playerTagInput) {
      const saved = loadSavedPlayerTag();
      if (saved && !playerTagInput.value.trim()) {
        playerTagInput.value = saved;
      }
      highlightTag = playerTagInput.value.trim();
    }
    if (btnSubmitRun) {
      btnSubmitRun.disabled = false;
    }

    renderPostRunSummary(runSummary, localBestResult);

    if (!isOpenState) {
      isOpenState = true;
      backdrop.classList.remove("is-hidden");
      backdrop.setAttribute("aria-hidden", "false");
      await onOpen();
    }
    await loadLeaderboardPage(0);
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

  triggerBtn?.addEventListener("click", () => {
    void openModalInternal({ track: typeof getActiveTrack === "function" ? getActiveTrack() : null });
  });
  btnClose?.addEventListener("click", () => {
    void close();
  });
  backdrop.addEventListener("click", (event) => {
    if (event.target === backdrop) {
      void close();
    }
  });
  btnSubmitRun?.addEventListener("click", () => {
    void handleSubmitRunClick();
  });
  btnSyncDemo?.addEventListener("click", () => {
    void handleSyncDemoClick();
  });
  btnPrev?.addEventListener("click", () => {
    if (currentPage > 0) {
      void loadLeaderboardPage(currentPage - 1);
    }
  });
  btnNext?.addEventListener("click", () => {
    if (currentPage + 1 < totalPages) {
      void loadLeaderboardPage(currentPage + 1);
    }
  });
  playerTagInput?.addEventListener("keydown", (event) => {
    if (event.code === "Enter") {
      event.preventDefault();
      void handleSubmitRunClick();
    }
  });
  window.addEventListener("keydown", (event) => {
    if (isOpenState && event.code === "Escape") {
      event.preventDefault();
      void close();
    }
  });

  return {
    open: () => openModalInternal({ track: typeof getActiveTrack === "function" ? getActiveTrack() : null }),
    openPostRun: (opts) => openModalInternal(opts),
    close,
    isOpen: () => isOpenState,
  };
}
