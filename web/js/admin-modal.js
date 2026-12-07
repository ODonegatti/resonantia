/**
 * RESONANTIA — Painel Discreto de Login Admin & Curadoria do Setlist
 * - Login via cookie HttpOnly (POST /api/admin/auth/login)
 * - Revisão de faixas enviadas: ouvir áudio sanitizado (/api/admin/tracks/{sha}/audio),
 *   testar em arena, aprovar no Setlist público ou recusar/bloquear reenvio.
 */

import { formatDurationSec } from "./demo-catalog.js";

const SOURCE_LABELS = {
  ADMIN_UPLOAD: "Curadoria",
  ADMIN_TIKTOK: "Curadoria (TikTok)",
  COMMUNITY_UPLOAD: "Comunidade (Arquivo)",
  COMMUNITY_TIKTOK: "Comunidade (TikTok)",
  UPLOAD: "Arquivo",
  DEMO_CC0: "Oficial",
};

export function initAdminModal({
  apiClient,
  isApiOnline,
  onSessionChanged = () => {},
  onCatalogMutated = () => {},
  onPlayAdminTrack = async () => {},
  onOpen = () => {},
  onClose = () => {},
} = {}) {
  const triggerBtn = document.getElementById("btn-open-admin");
  const backdrop = document.getElementById("admin-modal");
  const btnClose = document.getElementById("btn-admin-close");

  const offlineBox = document.getElementById("admin-offline-box");
  const loginBox = document.getElementById("admin-login-box");
  const loginForm = document.getElementById("admin-login-form");
  const usernameInput = document.getElementById("admin-username-input");
  const passwordInput = document.getElementById("admin-password-input");
  const btnLogin = document.getElementById("btn-admin-login");
  const loginFeedbackEl = document.getElementById("admin-login-feedback");

  const workspaceBox = document.getElementById("admin-workspace-box");
  const curatorNameEl = document.getElementById("admin-curator-name");
  const btnLogout = document.getElementById("btn-admin-logout");
  const statusBtns = document.querySelectorAll("[data-admin-status]");
  const listEl = document.getElementById("admin-track-list");
  const workspaceFeedbackEl = document.getElementById("admin-workspace-feedback");

  if (!backdrop) {
    return {
      open: async () => {},
      close: async () => {},
      refreshSession: async () => ({ authenticated: false, username: null }),
      isAuthenticated: () => false,
      isOpen: () => false,
    };
  }

  let isOpenState = false;
  let authenticated = false;
  let adminUsername = null;
  let activeStatusFilter = "PENDING_REVIEW";
  let busySha = "";

  const setLoginFeedback = (text = "", tone = "neutral") => {
    if (!loginFeedbackEl) return;
    loginFeedbackEl.textContent = text;
    loginFeedbackEl.dataset.tone = tone;
    loginFeedbackEl.classList.toggle("is-hidden", !text);
  };

  const setWorkspaceFeedback = (text = "", tone = "neutral") => {
    if (!workspaceFeedbackEl) return;
    workspaceFeedbackEl.textContent = text;
    workspaceFeedbackEl.dataset.tone = tone;
    workspaceFeedbackEl.classList.toggle("is-hidden", !text);
  };

  const syncHeaderTrigger = () => {
    if (!triggerBtn) return;
    triggerBtn.classList.toggle("is-authenticated", authenticated);
    triggerBtn.textContent = authenticated ? `Curadoria (${adminUsername || "Admin"})` : "Curadoria";
  };

  const syncView = () => {
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    offlineBox?.classList.toggle("is-hidden", online);
    loginBox?.classList.toggle("is-hidden", !online || authenticated);
    workspaceBox?.classList.toggle("is-hidden", !online || !authenticated);
    if (curatorNameEl) {
      curatorNameEl.textContent = authenticated ? `Curador ativo: ${adminUsername || "admin"}` : "";
    }
    syncHeaderTrigger();
  };

  const refreshSession = async () => {
    const online = typeof isApiOnline === "function" ? isApiOnline() : false;
    if (!online || !apiClient?.getAdminSession) {
      authenticated = false;
      adminUsername = null;
      syncView();
      onSessionChanged({ authenticated: false, username: null });
      return { authenticated: false, username: null };
    }
    try {
      const res = await apiClient.getAdminSession();
      authenticated = Boolean(res?.data?.authenticated);
      adminUsername = authenticated ? res.data.username || "admin" : null;
    } catch {
      authenticated = false;
      adminUsername = null;
    }
    syncView();
    onSessionChanged({ authenticated, username: adminUsername });
    return { authenticated, username: adminUsername };
  };

  const renderQueueItems = (items = []) => {
    if (!listEl) return;
    listEl.innerHTML = "";
    if (!Array.isArray(items) || items.length === 0) {
      const empty = document.createElement("div");
      empty.className = "catalog-empty-state";
      empty.textContent =
        activeStatusFilter === "PENDING_REVIEW"
          ? "Nenhuma música aguardando aprovação no momento."
          : activeStatusFilter === "APPROVED"
            ? "Nenhuma música aprovada listada."
            : "Nenhuma música recusada registrada.";
      listEl.appendChild(empty);
      return;
    }

    items.forEach((item) => {
      const sha = item.trackSha256;
      const row = document.createElement("article");
      row.className = "admin-track-row";

      const head = document.createElement("div");
      head.className = "admin-track-head";

      const titleWrap = document.createElement("div");
      titleWrap.className = "admin-track-titles";
      const h3 = document.createElement("h3");
      h3.className = "admin-track-name";
      h3.textContent = item.title || "Sem título";
      const sub = document.createElement("p");
      sub.className = "admin-track-sub";
      const bpmTxt = item.bpm ? `${Math.round(Number(item.bpm))} BPM` : "-- BPM";
      const durTxt = item.durationSec ? formatDurationSec(item.durationSec) : "--:--";
      const sourceLabel = SOURCE_LABELS[item.sourceType] || item.sourceType || "Envio";
      sub.textContent = `${item.artist || "Artista desconhecido"} · ${sourceLabel} · ${bpmTxt} · ${durTxt}`;
      titleWrap.append(h3, sub);

      const badge = document.createElement("span");
      badge.className = "admin-status-tag";
      badge.dataset.status = item.moderationStatus;
      badge.textContent =
        item.moderationStatus === "APPROVED"
          ? "No Setlist"
          : item.moderationStatus === "REJECTED"
            ? "Recusada"
            : item.hasChart
              ? "Pronta p/ revisão"
              : "Processando";
      head.append(titleWrap, badge);
      row.appendChild(head);

      if (item.sourceUrl) {
        const linkNote = document.createElement("p");
        linkNote.className = "admin-source-note";
        linkNote.textContent = `Origem: ${item.sourceUrl}`;
        row.appendChild(linkNote);
      }
      if (item.rejectionReason) {
        const reasonNote = document.createElement("p");
        reasonNote.className = "admin-reason-note";
        reasonNote.textContent = `Motivo: ${item.rejectionReason}`;
        row.appendChild(reasonNote);
      }

      if (item.moderationStatus !== "REJECTED") {
        const audioWrap = document.createElement("div");
        audioWrap.className = "admin-audio-preview";
        const audio = document.createElement("audio");
        audio.controls = true;
        audio.preload = "none";
        audio.src = apiClient.getAdminTrackAudioUrl(sha);
        audioWrap.appendChild(audio);
        row.appendChild(audioWrap);
      }

      const actions = document.createElement("div");
      actions.className = "admin-track-actions";

      if (item.hasChart && item.moderationStatus !== "REJECTED") {
        const btnPlay = document.createElement("button");
        btnPlay.type = "button";
        btnPlay.className = "ghost-action-btn";
        btnPlay.textContent = "Testar na Arena";
        btnPlay.disabled = busySha === sha;
        btnPlay.addEventListener("click", async () => {
          await close({ resumeIfWasPlaying: false });
          await onPlayAdminTrack(item);
        });
        actions.appendChild(btnPlay);
      }

      if (item.moderationStatus !== "APPROVED") {
        const btnApprove = document.createElement("button");
        btnApprove.type = "button";
        btnApprove.className = "primary-action-btn admin-approve-btn";
        btnApprove.textContent = item.hasChart ? "Aprovar no Setlist" : "Aguardar análise";
        btnApprove.disabled = !item.hasChart || busySha === sha;
        btnApprove.addEventListener("click", async () => {
          busySha = sha;
          setWorkspaceFeedback("Aprovando faixa para o Setlist...", "active");
          try {
            await apiClient.approveAdminTrack(sha);
            setWorkspaceFeedback(`"${item.title}" aprovada e publicada no Setlist!`, "ready");
            onCatalogMutated();
            await loadQueue();
          } catch (err) {
            setWorkspaceFeedback(err instanceof Error ? err.message : "Erro ao aprovar.", "error");
          } finally {
            busySha = "";
          }
        });
        actions.appendChild(btnApprove);
      }

      if (item.moderationStatus !== "REJECTED") {
        const btnReject = document.createElement("button");
        btnReject.type = "button";
        btnReject.className = "danger-action-btn";
        btnReject.textContent = "Recusar e Bloquear";
        btnReject.disabled = busySha === sha;
        btnReject.addEventListener("click", async () => {
          busySha = sha;
          setWorkspaceFeedback("Removendo áudio e bloqueando reenvio...", "active");
          try {
            await apiClient.rejectAdminTrack(sha, {
              reason: "Recusada pela curadoria do Setlist",
              blockHash: true,
            });
            setWorkspaceFeedback(`"${item.title}" recusada e bloqueada.`, "neutral");
            onCatalogMutated();
            await loadQueue();
          } catch (err) {
            setWorkspaceFeedback(err instanceof Error ? err.message : "Erro ao recusar.", "error");
          } finally {
            busySha = "";
          }
        });
        actions.appendChild(btnReject);
      }

      row.appendChild(actions);
      listEl.appendChild(row);
    });
  };

  const loadQueue = async () => {
    if (!authenticated || !apiClient?.listAdminTracks) {
      return;
    }
    statusBtns.forEach((btn) => {
      btn.classList.toggle("is-active", btn.dataset.adminStatus === activeStatusFilter);
    });
    if (listEl) {
      listEl.innerHTML = `<div class="catalog-empty-state">Carregando músicas...</div>`;
    }
    try {
      const res = await apiClient.listAdminTracks({ status: activeStatusFilter, page: 0, size: 25 });
      renderQueueItems(res?.data?.items || []);
    } catch (err) {
      if (err?.status === 401) {
        authenticated = false;
        adminUsername = null;
        syncView();
        onSessionChanged({ authenticated: false, username: null });
        setLoginFeedback("Sessão encerrada. Entre novamente.", "error");
        return;
      }
      setWorkspaceFeedback(err instanceof Error ? err.message : "Falha ao carregar lista.", "error");
    }
  };

  const open = async () => {
    if (isOpenState) return;
    isOpenState = true;
    setLoginFeedback("", "neutral");
    setWorkspaceFeedback("", "neutral");
    backdrop.classList.remove("is-hidden");
    backdrop.setAttribute("aria-hidden", "false");
    await onOpen();
    await refreshSession();
    if (authenticated) {
      await loadQueue();
    } else {
      usernameInput?.focus();
    }
  };

  const close = async ({ resumeIfWasPlaying = true } = {}) => {
    if (!isOpenState) return;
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

  loginForm?.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (!apiClient?.adminLogin) return;
    if (btnLogin) btnLogin.disabled = true;
    setLoginFeedback("Autenticando...", "active");
    try {
      const res = await apiClient.adminLogin({
        username: usernameInput?.value || "admin",
        password: passwordInput?.value || "",
      });
      authenticated = Boolean(res?.data?.authenticated);
      adminUsername = res?.data?.username || "admin";
      if (passwordInput) passwordInput.value = "";
      setLoginFeedback("", "neutral");
      syncView();
      onSessionChanged({ authenticated, username: adminUsername });
      await loadQueue();
    } catch (err) {
      setLoginFeedback(err instanceof Error ? err.message : "Credenciais inválidas.", "error");
    } finally {
      if (btnLogin) btnLogin.disabled = false;
    }
  });

  btnLogout?.addEventListener("click", async () => {
    if (apiClient?.adminLogout) {
      try {
        await apiClient.adminLogout();
      } catch {
        // Ignora erro ao limpar sessao local
      }
    }
    authenticated = false;
    adminUsername = null;
    syncView();
    onSessionChanged({ authenticated: false, username: null });
    setLoginFeedback("Sessão encerrada com segurança.", "neutral");
  });

  statusBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      activeStatusFilter = btn.dataset.adminStatus || "PENDING_REVIEW";
      void loadQueue();
    });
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
    refreshSession,
    isAuthenticated: () => authenticated,
    isOpen: () => isOpenState,
  };
}
