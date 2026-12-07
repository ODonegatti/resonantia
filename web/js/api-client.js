/**
 * RESONANTIA — Cliente REST & SSE da API Java 21 / Spring Boot 3 (Sprint 7 / Card #3)
 * Cobre integralmente os endpoints da Sprint 4 sem dependencias externas:
 *   - GET  /api/health
 *   - POST /api/tracks (multipart/form-data -> 200 OK cache hit | 202 Accepted job)
 *   - GET  /api/jobs/{jobId}
 *   - GET  /api/jobs/{jobId}/stream (SSE event: job-status, JobStatusEventDto camelCase)
 *   - GET  /api/tracks/{sha256}
 *   - GET  /api/tracks/{sha256}/chart (JSON bruto + header X-Cache)
 *   - POST /api/tracks/{sha256}/runs (SubmitRunRequest -> 201 Created)
 *   - GET  /api/tracks/{sha256}/leaderboard?page=0&size=20 (paginado + X-Cache)
 */

export const PLAYER_TAG_REGEX = /^[A-Za-z0-9_-]{2,32}$/;
export const SHA256_REGEX = /^[0-9a-fA-F]{64}$/;
export const MAX_UPLOAD_SIZE_BYTES = 30 * 1024 * 1024;
export const ALLOWED_AUDIO_EXTENSIONS = Object.freeze([".mp3", ".wav", ".ogg"]);
export const ALLOWED_TIKTOK_HOSTS = Object.freeze([
  "tiktok.com",
  "www.tiktok.com",
  "m.tiktok.com",
  "vm.tiktok.com",
  "vt.tiktok.com",
]);
export const MAX_TIKTOK_URL_LENGTH = 512;
export const TERMINAL_JOB_STATUSES = new Set(["COMPLETED", "FAILED"]);

export class ApiError extends Error {
  constructor(message, { status = 0, title = "", detail = "", retryAfterSec = null, rateLimit = null, payload = null } = {}) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.title = title;
    this.detail = detail;
    this.retryAfterSec = retryAfterSec;
    this.rateLimit = rateLimit;
    this.payload = payload;
  }
}

export function validatePlayerTag(rawTag) {
  const cleaned = typeof rawTag === "string" ? rawTag.trim() : "";
  if (!cleaned) {
    return { valid: false, value: "", error: "Informe uma Player Tag (2 a 32 caracteres)." };
  }
  if (!PLAYER_TAG_REGEX.test(cleaned)) {
    return {
      valid: false,
      value: cleaned,
      error: "Use 2 a 32 caracteres: letras, números, '_' ou '-'.",
    };
  }
  return { valid: true, value: cleaned, error: "" };
}

export function normalizeSha256(sha256) {
  const cleaned = typeof sha256 === "string" ? sha256.trim() : "";
  if (!SHA256_REGEX.test(cleaned)) {
    throw new ApiError("SHA-256 inválido (esperado 64 caracteres hexadecimais).", { status: 400 });
  }
  return cleaned.toLowerCase();
}

export function validateUploadFile(file) {
  if (!file || typeof file.name !== "string") {
    return { valid: false, error: "Selecione um arquivo de áudio MP3, WAV ou OGG." };
  }
  const lowerName = file.name.trim().toLowerCase();
  const hasAllowedExt = ALLOWED_AUDIO_EXTENSIONS.some((ext) => lowerName.endsWith(ext));
  if (!hasAllowedExt) {
    return {
      valid: false,
      error: "Formato não suportado. Envie arquivos .mp3, .wav ou .ogg.",
    };
  }
  const sizeBytes = Number(file.size || 0);
  if (sizeBytes <= 0) {
    return { valid: false, error: "O arquivo selecionado está vazio." };
  }
  if (sizeBytes > MAX_UPLOAD_SIZE_BYTES) {
    const mb = (sizeBytes / (1024 * 1024)).toFixed(1);
    return {
      valid: false,
      error: `Arquivo muito grande (${mb} MB). Limite máximo: 30 MB.`,
    };
  }
  return { valid: true, error: "" };
}

export function validateTikTokUrl(rawUrl) {
  const cleaned = typeof rawUrl === "string" ? rawUrl.trim() : "";
  if (!cleaned) {
    return { valid: false, value: "", error: "Cole o link de um vídeo público do TikTok." };
  }
  if (cleaned.length > MAX_TIKTOK_URL_LENGTH) {
    return { valid: false, value: cleaned, error: "Link muito longo (máximo 512 caracteres)." };
  }
  if (/\s/.test(cleaned)) {
    return { valid: false, value: cleaned, error: "O link não deve conter espaços." };
  }
  let parsed;
  try {
    parsed = new URL(cleaned);
  } catch {
    return { valid: false, value: cleaned, error: "Formato de URL inválido. Use https://www.tiktok.com/..." };
  }
  if (parsed.protocol !== "https:") {
    return { valid: false, value: cleaned, error: "Use um link HTTPS oficial do TikTok (https://...)." };
  }
  if (parsed.username || parsed.password) {
    return { valid: false, value: cleaned, error: "Credenciais na URL não são permitidas." };
  }
  if (parsed.port && parsed.port !== "443") {
    return { valid: false, value: cleaned, error: "Porta não permitida na URL." };
  }
  const host = parsed.hostname.toLowerCase().replace(/\.+$/, "");
  if (!ALLOWED_TIKTOK_HOSTS.includes(host)) {
    return {
      valid: false,
      value: cleaned,
      error: "Domínio inválido. Use um link oficial do TikTok (tiktok.com, vm.tiktok.com ou vt.tiktok.com).",
    };
  }
  if (!parsed.pathname || parsed.pathname === "/") {
    return { valid: false, value: cleaned, error: "Informe o link completo de um vídeo específico do TikTok." };
  }
  return { valid: true, value: cleaned, error: "" };
}

export function extractRateLimitHeaders(headers) {
  if (!headers || typeof headers.get !== "function") {
    return null;
  }
  const limitRaw = headers.get("x-ratelimit-limit");
  const remRaw = headers.get("x-ratelimit-remaining");
  const resetRaw = headers.get("x-ratelimit-reset");
  const retryRaw = headers.get("retry-after");

  const limit = limitRaw !== null ? Number.parseInt(limitRaw, 10) : null;
  const remaining = remRaw !== null ? Number.parseInt(remRaw, 10) : null;
  const reset = resetRaw !== null ? Number.parseInt(resetRaw, 10) : null;
  const retryAfterSec = retryRaw !== null ? Number.parseInt(retryRaw, 10) : null;

  if (limit === null && remaining === null && reset === null && retryAfterSec === null) {
    return null;
  }
  return {
    limit: Number.isFinite(limit) ? limit : null,
    remaining: Number.isFinite(remaining) ? remaining : null,
    reset: Number.isFinite(reset) ? reset : null,
    retryAfterSec: Number.isFinite(retryAfterSec) ? retryAfterSec : null,
  };
}

export async function parseProblemDetailError(response) {
  const status = response.status;
  const rateLimit = extractRateLimitHeaders(response.headers);
  const retryAfterSec = rateLimit?.retryAfterSec ?? null;
  let payload = null;

  try {
    const text = await response.text();
    if (text && text.trim()) {
      payload = JSON.parse(text);
    }
  } catch {
    payload = null;
  }

  const title = payload && typeof payload.title === "string" ? payload.title : `HTTP ${status}`;
  const detail = payload && typeof payload.detail === "string" ? payload.detail : "";
  let message = detail || title || `Erro HTTP ${status}`;

  if (status === 401) {
    message = detail || "Usuário ou senha inválidos.";
  } else if (status === 413) {
    message = detail || "Arquivo excede o limite máximo de 30 MB.";
  } else if (status === 415) {
    message = detail || "Formato de áudio não suportado. Use MP3, WAV ou OGG.";
  } else if (status === 429) {
    const waitHint = retryAfterSec ? ` Aguarde ${retryAfterSec}s e tente novamente.` : "";
    message = `Limite de envios atingido no momento.${waitHint}`;
  } else if (status === 503) {
    message = detail || "Serviço temporariamente indisponível. Tente em instantes.";
  }

  return new ApiError(message, {
    status,
    title,
    detail,
    retryAfterSec,
    rateLimit,
    payload,
  });
}

export function createApiClient({
  baseUrl = "/api",
  fetchImpl = (...args) => globalThis.fetch(...args),
  EventSourceImpl = globalThis.EventSource,
  nowImpl = () => (globalThis.performance ? globalThis.performance.now() : Date.now()),
} = {}) {
  const normalizedBase = baseUrl.replace(/\/+$/, "");

  async function checkHealth({ timeoutMs = 2000 } = {}) {
    const controller = typeof AbortController !== "undefined" ? new AbortController() : null;
    const timerId = controller ? setTimeout(() => controller.abort(), timeoutMs) : null;
    try {
      const response = await fetchImpl(`${normalizedBase}/health`, {
        method: "GET",
        headers: { Accept: "application/json" },
        cache: "no-store",
        credentials: "same-origin",
        signal: controller?.signal,
      });
      if (!response.ok) {
        return { online: false, status: "DOWN", dependencies: {} };
      }
      const payload = await response.json();
      const online = Boolean(payload && payload.status === "UP");
      return {
        online,
        status: payload?.status || (online ? "UP" : "DOWN"),
        dependencies: payload?.dependencies || {},
      };
    } catch {
      return { online: false, status: "DOWN", dependencies: {} };
    } finally {
      if (timerId !== null) {
        clearTimeout(timerId);
      }
    }
  }

  async function uploadTrack({ file, title = "", artist = "" }) {
    const validation = validateUploadFile(file);
    if (!validation.valid) {
      throw new ApiError(validation.error, { status: 400 });
    }

    const formData = new FormData();
    formData.append("file", file, file.name);
    if (title && title.trim()) {
      formData.append("title", title.trim());
    }
    if (artist && artist.trim()) {
      formData.append("artist", artist.trim());
    }

    const t0 = nowImpl();
    const response = await fetchImpl(`${normalizedBase}/tracks`, {
      method: "POST",
      body: formData,
      headers: { Accept: "application/json" },
      credentials: "same-origin",
    });
    const elapsedMs = Math.max(0, Math.round(nowImpl() - t0));

    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }

    const data = await response.json();
    return {
      status: response.status,
      data,
      cacheHit: Boolean(data.cacheHit),
      deduplicated: Boolean(data.deduplicated),
      readyImmediately: response.status === 200 && data.status === "COMPLETED",
      elapsedMs,
      rateLimit: extractRateLimitHeaders(response.headers),
    };
  }

  async function importTikTokTrack({ url, title = "", artist = "" }) {
    const check = validateTikTokUrl(url);
    if (!check.valid) {
      throw new ApiError(check.error, { status: 400 });
    }
    const payload = { url: check.value };
    if (title && title.trim()) {
      payload.title = title.trim();
    }
    if (artist && artist.trim()) {
      payload.artist = artist.trim();
    }

    const t0 = nowImpl();
    const response = await fetchImpl(`${normalizedBase}/tracks/import-tiktok`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      credentials: "same-origin",
      body: JSON.stringify(payload),
    });
    const elapsedMs = Math.max(0, Math.round(nowImpl() - t0));

    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }

    const data = await response.json();
    return {
      status: response.status,
      data,
      cacheHit: Boolean(data.cacheHit),
      deduplicated: Boolean(data.deduplicated),
      readyImmediately: response.status === 200 && data.status === "COMPLETED",
      elapsedMs,
      rateLimit: extractRateLimitHeaders(response.headers),
    };
  }

  async function listTracks({ q = "", page = 0, size = 20 } = {}) {
    const safePage = Math.max(0, Math.floor(Number(page) || 0));
    const safeSize = Math.max(1, Math.min(50, Math.floor(Number(size) || 20)));
    const params = new URLSearchParams();
    if (typeof q === "string" && q.trim()) {
      params.set("q", q.trim());
    }
    params.set("page", String(safePage));
    params.set("size", String(safeSize));

    const t0 = nowImpl();
    const response = await fetchImpl(`${normalizedBase}/tracks?${params.toString()}`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
    });
    const elapsedMs = Math.max(0, Math.round(nowImpl() - t0));
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data, elapsedMs };
  }

  function getTrackAudioUrl(sha256) {
    const cleanSha = normalizeSha256(sha256);
    return `${normalizedBase}/tracks/${cleanSha}/audio`;
  }

  async function getJob(jobId) {
    const response = await fetchImpl(`${normalizedBase}/jobs/${encodeURIComponent(jobId)}`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  async function getMediaImportStatus(importId) {
    const response = await fetchImpl(`${normalizedBase}/imports/${encodeURIComponent(importId)}`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
      credentials: "same-origin",
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  function subscribeJobStream(jobId, { streamUrl = "", onStatus = () => {}, onError = () => {}, onClose = () => {}, fallbackPollMs = 1500 } = {}) {
    let closed = false;
    let terminalReached = false;
    let es = null;
    let pollTimer = null;

    const cleanup = () => {
      if (closed) {
        return;
      }
      closed = true;
      if (es) {
        try {
          es.close();
        } catch {
          // Ignora falha ao fechar EventSource
        }
        es = null;
      }
      if (pollTimer !== null) {
        clearInterval(pollTimer);
        pollTimer = null;
      }
      onClose();
    };

    const handleEventPayload = (dto) => {
      if (closed || !dto || typeof dto !== "object") {
        return;
      }
      onStatus(dto);
      if (TERMINAL_JOB_STATUSES.has(dto.status)) {
        terminalReached = true;
        cleanup();
      }
    };

    const startFallbackPolling = () => {
      if (closed || terminalReached || pollTimer !== null) {
        return;
      }
      const pollOnce = async () => {
        if (closed || terminalReached) {
          return;
        }
        try {
          const res = await getJob(jobId);
          handleEventPayload(res.data);
        } catch (err) {
          if (!closed && !terminalReached) {
            onError(err);
          }
        }
      };
      void pollOnce();
      pollTimer = setInterval(() => {
        void pollOnce();
      }, fallbackPollMs);
    };

    const targetUrl = streamUrl || `${normalizedBase}/jobs/${encodeURIComponent(jobId)}/stream`;
    if (typeof EventSourceImpl === "function") {
      try {
        es = new EventSourceImpl(targetUrl);
        es.addEventListener("job-status", (event) => {
          try {
            const parsed = JSON.parse(event.data);
            handleEventPayload(parsed);
          } catch (err) {
            onError(err);
          }
        });
        es.onerror = () => {
          if (closed || terminalReached) {
            return;
          }
          // Se o stream SSE cair antes do estado terminal, aciona fallback seguro via GET /api/jobs/{jobId}
          if (es) {
            try {
              es.close();
            } catch {
              // Ignora erro ao encerrar stream instavel
            }
            es = null;
          }
          startFallbackPolling();
        };
      } catch {
        startFallbackPolling();
      }
    } else {
      startFallbackPolling();
    }

    return {
      close: cleanup,
      isClosed: () => closed,
    };
  }

  async function getTrackMetadata(sha256) {
    const cleanSha = normalizeSha256(sha256);
    const response = await fetchImpl(`${normalizedBase}/tracks/${cleanSha}`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
    });
    if (response.status === 404) {
      return { exists: false, status: 404, data: null };
    }
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { exists: true, status: response.status, data };
  }

  async function getTrackChart(sha256, { accessToken = "" } = {}) {
    const cleanSha = normalizeSha256(sha256);
    const t0 = nowImpl();
    const tokenQuery =
      typeof accessToken === "string" && accessToken.trim()
        ? `?accessToken=${encodeURIComponent(accessToken.trim())}`
        : "";
    const response = await fetchImpl(`${normalizedBase}/tracks/${cleanSha}/chart${tokenQuery}`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
      credentials: "same-origin",
    });
    const elapsedMs = Math.max(0, Math.round(nowImpl() - t0));
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const rawJson = await response.text();
    const parsed = JSON.parse(rawJson);
    const cacheStatus = response.headers?.get?.("x-cache") || "UNKNOWN";
    return {
      rawJson,
      parsed,
      cacheStatus,
      elapsedMs,
    };
  }

  async function submitRun(sha256, runRequest) {
    const cleanSha = normalizeSha256(sha256);
    const tagCheck = validatePlayerTag(runRequest?.playerTag);
    if (!tagCheck.valid) {
      throw new ApiError(tagCheck.error, { status: 400 });
    }
    const payload = {
      playerTag: tagCheck.value,
      score: Math.max(0, Math.round(Number(runRequest.score || 0))),
      accuracy: Number(Number(runRequest.accuracy || 0).toFixed(2)),
      maxCombo: Math.max(0, Math.round(Number(runRequest.maxCombo || 0))),
      perfectCount: Math.max(0, Math.round(Number(runRequest.perfectCount || 0))),
      greatCount: Math.max(0, Math.round(Number(runRequest.greatCount || 0))),
      offBeatCount: Math.max(0, Math.round(Number(runRequest.offBeatCount || 0))),
      telemetryJson:
        runRequest.telemetryJson && typeof runRequest.telemetryJson === "object"
          ? runRequest.telemetryJson
          : {},
    };

    const response = await fetchImpl(`${normalizedBase}/tracks/${cleanSha}/runs`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify(payload),
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return {
      status: response.status,
      data,
      rateLimit: extractRateLimitHeaders(response.headers),
    };
  }

  async function getLeaderboard(sha256, { page = 0, size = 20 } = {}) {
    const cleanSha = normalizeSha256(sha256);
    const safePage = Math.max(0, Math.floor(Number(page) || 0));
    const safeSize = Math.max(1, Math.min(100, Math.floor(Number(size) || 20)));
    const t0 = nowImpl();
    const response = await fetchImpl(
      `${normalizedBase}/tracks/${cleanSha}/leaderboard?page=${safePage}&size=${safeSize}`,
      {
        method: "GET",
        headers: { Accept: "application/json" },
        cache: "no-store",
      }
    );
    const elapsedMs = Math.max(0, Math.round(nowImpl() - t0));
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    const cacheStatus = response.headers?.get?.("x-cache") || "UNKNOWN";
    return {
      status: response.status,
      data,
      cacheStatus,
      elapsedMs,
    };
  }

  async function getAdminSession() {
    const response = await fetchImpl(`${normalizedBase}/admin/auth/session`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
      credentials: "same-origin",
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  async function adminLogin({ username, password }) {
    const response = await fetchImpl(`${normalizedBase}/admin/auth/login`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      credentials: "same-origin",
      body: JSON.stringify({
        username: String(username || "").trim(),
        password: String(password || ""),
      }),
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  async function adminLogout() {
    const response = await fetchImpl(`${normalizedBase}/admin/auth/logout`, {
      method: "POST",
      headers: { Accept: "application/json" },
      credentials: "same-origin",
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  async function listAdminTracks({ status = "PENDING_REVIEW", page = 0, size = 20 } = {}) {
    const params = new URLSearchParams();
    params.set("status", status);
    params.set("page", String(Math.max(0, Math.floor(Number(page) || 0))));
    params.set("size", String(Math.max(1, Math.min(50, Math.floor(Number(size) || 20)))));
    const response = await fetchImpl(`${normalizedBase}/admin/tracks?${params.toString()}`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
      credentials: "same-origin",
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  function getAdminTrackAudioUrl(sha256) {
    const cleanSha = normalizeSha256(sha256);
    return `${normalizedBase}/admin/tracks/${cleanSha}/audio`;
  }

  async function getAdminTrackChart(sha256) {
    const cleanSha = normalizeSha256(sha256);
    const response = await fetchImpl(`${normalizedBase}/admin/tracks/${cleanSha}/chart`, {
      method: "GET",
      headers: { Accept: "application/json" },
      cache: "no-store",
      credentials: "same-origin",
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const rawJson = await response.text();
    return { rawJson, parsed: JSON.parse(rawJson) };
  }

  async function approveAdminTrack(sha256) {
    const cleanSha = normalizeSha256(sha256);
    const response = await fetchImpl(`${normalizedBase}/admin/tracks/${cleanSha}/approve`, {
      method: "POST",
      headers: { Accept: "application/json" },
      credentials: "same-origin",
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  async function rejectAdminTrack(sha256, { reason = "", blockHash = true } = {}) {
    const cleanSha = normalizeSha256(sha256);
    const response = await fetchImpl(`${normalizedBase}/admin/tracks/${cleanSha}/reject`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      credentials: "same-origin",
      body: JSON.stringify({
        reason: String(reason || "").trim() || null,
        blockHash: Boolean(blockHash),
      }),
    });
    if (!response.ok) {
      throw await parseProblemDetailError(response);
    }
    const data = await response.json();
    return { status: response.status, data };
  }

  return {
    checkHealth,
    listTracks,
    uploadTrack,
    importTikTokTrack,
    getMediaImportStatus,
    getJob,
    subscribeJobStream,
    getTrackMetadata,
    getTrackChart,
    getTrackAudioUrl,
    submitRun,
    getLeaderboard,
    getAdminSession,
    adminLogin,
    adminLogout,
    listAdminTracks,
    getAdminTrackAudioUrl,
    getAdminTrackChart,
    approveAdminTrack,
    rejectAdminTrack,
  };
}
