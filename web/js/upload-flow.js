/**
 * RESONANTIA — Máquina de Estados Pura dos Fluxos UPLOAD TRACK & IMPORT TIKTOK (Sprint 7)
 * Orquestra:
 *   1. Validação cliente (arquivo MP3/WAV/OGG <= 20 MB ou link HTTPS oficial do TikTok)
 *   2. POST /api/tracks ou POST /api/tracks/import-tiktok:
 *      - 200 OK (SHA-256 CACHE HIT) -> GET /api/tracks/{sha256}/chart imediato
 *      - 202 Accepted -> SSE GET /api/jobs/{jobId}/stream (QUEUED -> PROCESSING -> COMPLETED|FAILED)
 *        -> GET /api/tracks/{sha256}/chart
 *   3. Tratamento padronizado RFC 7807 (400, 413, 415, 422, 429 + Retry-After, 502/503/504, FAILED).
 */

import { ApiError, validateTikTokUrl, validateUploadFile } from "./api-client.js";

export function deriveDefaultTitle(filename = "") {
  const base = String(filename)
    .replace(/^.*[\\/]/, "")
    .replace(/\.[^.]+$/, "")
    .replace(/[_-]+/g, " ")
    .replace(/\s+/g, " ")
    .trim();
  return base || "Untitled Track";
}

function sleepMs(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function runIngestionStateMachine({
  apiClient,
  initialTitle,
  initialArtist,
  uploadingMessage,
  submitRequest,
  onStateChange = () => {},
  pollIntervalMs = 1200,
  maxPollAttempts = 180,
}) {
  let cancelled = false;
  let activeStream = null;

  const emit = (state) => {
    if (!cancelled) {
      onStateChange(state);
    }
  };

  const cancel = () => {
    cancelled = true;
    if (activeStream) {
      activeStream.close();
      activeStream = null;
    }
  };

  const promise = (async () => {
    emit({
      phase: "UPLOADING",
      title: initialTitle,
      artist: initialArtist,
      message: uploadingMessage,
    });

    let uploadRes;
    try {
      uploadRes = await submitRequest();
    } catch (err) {
      const status = err instanceof ApiError ? err.status : 0;
      const retryAfterSec = err instanceof ApiError ? err.retryAfterSec : null;
      const message = err instanceof Error ? err.message : String(err);
      emit({ phase: "ERROR", status, message, retryAfterSec });
      throw err;
    }

    if (cancelled) {
      return null;
    }

    let uploadData = uploadRes.data;
    let readyImmediately = Boolean(uploadRes.readyImmediately);

    // Importação TikTok assíncrona (`202 Accepted` com `importId`, sem `trackSha256` imediato)
    if (uploadData && uploadData.importId && !uploadData.trackSha256) {
      const importId = uploadData.importId;
      emit({
        phase: "EXTRACTING",
        importId,
        title: uploadData.title || initialTitle,
        artist: uploadData.artist || initialArtist,
        message: "Extraindo e higienizando áudio em alta qualidade...",
      });

      let currentImport = uploadData;
      let attempts = 0;
      while (!cancelled && currentImport.status === "FETCHING") {
        attempts += 1;
        if (attempts > maxPollAttempts) {
          const timeoutErr = new ApiError("Tempo limite excedido aguardando extração do áudio.", { status: 504 });
          emit({ phase: "ERROR", status: 504, message: timeoutErr.message, retryAfterSec: null });
          throw timeoutErr;
        }
        await sleepMs(pollIntervalMs);
        if (cancelled) {
          return null;
        }
        const pollRes = await apiClient.getMediaImportStatus(importId);
        currentImport = pollRes?.data || currentImport;
      }

      if (cancelled) {
        return null;
      }

      if (currentImport.status === "FAILED") {
        const failMsg = currentImport.errorMessage || "Não foi possível importar este áudio.";
        const err = new ApiError(failMsg, { status: 422, payload: currentImport });
        emit({
          phase: "FAILED",
          importId,
          errorCode: currentImport.errorCode || "IMPORT_FAILED",
          message: failMsg,
        });
        throw err;
      }

      uploadData = currentImport;
      readyImmediately = currentImport.status === "COMPLETED";
    }

    const sha256 = uploadData.trackSha256;
    const resolvedTitle = uploadData.title || initialTitle || "Untitled Track";
    const resolvedArtist = uploadData.artist || initialArtist || "Unknown Artist";
    const moderationStatus = uploadData.moderationStatus || "APPROVED";
    const chartAccessToken = uploadData.chartAccessToken || "";
    const isPendingModeration = moderationStatus === "PENDING_REVIEW";
    const audioUrl =
      !isPendingModeration && typeof apiClient.getTrackAudioUrl === "function"
        ? apiClient.getTrackAudioUrl(sha256)
        : !isPendingModeration
          ? `/api/tracks/${sha256}/audio`
          : null;

    const fetchChart = () =>
      chartAccessToken
        ? apiClient.getTrackChart(sha256, { accessToken: chartAccessToken })
        : apiClient.getTrackChart(sha256);

    // Fast-path: 200 OK (Cache Hit ou Beatmap já pronto)
    if (readyImmediately) {
      emit({
        phase: "CACHE_HIT",
        trackSha256: sha256,
        title: resolvedTitle,
        artist: resolvedArtist,
        audioUrl,
        moderationStatus,
        chartAccessToken: chartAccessToken || null,
        cacheHit: uploadRes.cacheHit,
        deduplicated: uploadRes.deduplicated,
        uploadElapsedMs: uploadRes.elapsedMs,
        rateLimit: uploadRes.rateLimit,
        message: "Faixa pronta! Carregando partitura...",
      });

      const chartRes = await fetchChart();
      if (cancelled) {
        return null;
      }

      const readyState = {
        phase: "READY",
        trackSha256: sha256,
        title: resolvedTitle,
        artist: resolvedArtist,
        audioUrl,
        moderationStatus,
        chartAccessToken: chartAccessToken || null,
        cacheHit: uploadRes.cacheHit,
        deduplicated: uploadRes.deduplicated,
        uploadElapsedMs: uploadRes.elapsedMs,
        chartElapsedMs: chartRes.elapsedMs,
        chartCacheStatus: chartRes.cacheStatus,
        processingMs: 0,
        workerId: null,
        chartRawJson: chartRes.rawJson,
        chartParsed: chartRes.parsed,
        message: isPendingModeration
          ? "Pronta para tocar localmente em RAM!"
          : "Pronta para o Setlist!",
      };
      emit(readyState);
      return readyState;
    }

    // Caminho assincrono: 202 Accepted -> SSE GET /api/jobs/{jobId}/stream
    const jobId = uploadData.jobId;
    const streamUrl = uploadData.streamUrl || "";
    emit({
      phase: "QUEUED",
      jobId,
      trackSha256: sha256,
      title: resolvedTitle,
      artist: resolvedArtist,
      audioUrl,
      moderationStatus,
      chartAccessToken: chartAccessToken || null,
      deduplicated: uploadRes.deduplicated,
      uploadElapsedMs: uploadRes.elapsedMs,
      rateLimit: uploadRes.rateLimit,
      workerId: null,
      processingMs: null,
      message: "Na fila de análise rítmica...",
    });

    const terminalDto = await new Promise((resolve, reject) => {
      activeStream = apiClient.subscribeJobStream(jobId, {
        streamUrl,
        onStatus: (dto) => {
          if (cancelled) {
            return;
          }
          if (dto.status === "QUEUED") {
            emit({
              phase: "QUEUED",
              jobId,
              trackSha256: sha256,
              title: resolvedTitle,
              artist: resolvedArtist,
              workerId: dto.workerId || null,
              attemptCount: dto.attemptCount || 0,
              message: "Job enfileirado em resonantia:tracks:stream...",
            });
          } else if (dto.status === "PROCESSING") {
            emit({
              phase: "PROCESSING",
              jobId,
              trackSha256: sha256,
              title: resolvedTitle,
              artist: resolvedArtist,
              workerId: dto.workerId || "worker",
              attemptCount: dto.attemptCount || 1,
              message: `Inferência PyTorch TCN em curso (${dto.workerId || "worker CPU"})...`,
            });
          } else if (dto.status === "COMPLETED") {
            resolve(dto);
          } else if (dto.status === "FAILED") {
            const failMsg =
              dto.errorMessage ||
              `Falha no processamento (${dto.errorCode || "WORKER_FAILED"}).`;
            const err = new ApiError(failMsg, { status: 422, payload: dto });
            emit({
              phase: "FAILED",
              jobId,
              trackSha256: sha256,
              errorCode: dto.errorCode || "WORKER_FAILED",
              message: failMsg,
            });
            reject(err);
          }
        },
        onError: (err) => {
          if (!cancelled) {
            emit({
              phase: "ERROR",
              status: err instanceof ApiError ? err.status : 0,
              message: err instanceof Error ? err.message : "Erro ao acompanhar status do job.",
              retryAfterSec: err instanceof ApiError ? err.retryAfterSec : null,
            });
            reject(err);
          }
        },
      });
    });

    activeStream = null;
    if (cancelled) {
      return null;
    }

    const chartRes = chartAccessToken
      ? await apiClient.getTrackChart(sha256, { accessToken: chartAccessToken })
      : await apiClient.getTrackChart(sha256);
    if (cancelled) {
      return null;
    }

    const readyState = {
      phase: "READY",
      jobId,
      trackSha256: sha256,
      title: resolvedTitle,
      artist: resolvedArtist,
      audioUrl,
      moderationStatus,
      chartAccessToken: chartAccessToken || null,
      cacheHit: false,
      deduplicated: uploadRes.deduplicated,
      uploadElapsedMs: uploadRes.elapsedMs,
      chartElapsedMs: chartRes.elapsedMs,
      chartCacheStatus: chartRes.cacheStatus,
      processingMs: terminalDto.processingMs ?? 0,
      workerId: terminalDto.workerId || null,
      chartRawJson: chartRes.rawJson,
      chartParsed: chartRes.parsed,
      message: isPendingModeration
        ? "Pronta para tocar localmente e enviada para curadoria!"
        : "Partitura pronta e adicionada ao Setlist!",
    };
    emit(readyState);
    return readyState;
  })();

  return { promise, cancel };
}

export function startTrackUploadFlow({
  apiClient,
  file,
  title = "",
  artist = "",
  onStateChange = () => {},
}) {
  const check = validateUploadFile(file);
  if (!check.valid) {
    const err = new ApiError(check.error, { status: 400 });
    onStateChange({ phase: "ERROR", status: 400, message: err.message, retryAfterSec: null });
    return { promise: Promise.reject(err), cancel: () => {} };
  }

  const effectiveTitle = title.trim() || deriveDefaultTitle(file.name);
  const effectiveArtist = artist.trim() || "Local Upload";

  return runIngestionStateMachine({
    apiClient,
    initialTitle: effectiveTitle,
    initialArtist: effectiveArtist,
    uploadingMessage: "Enviando áudio e calculando SHA-256 no servidor...",
    submitRequest: () =>
      apiClient.uploadTrack({
        file,
        title: effectiveTitle,
        artist: effectiveArtist,
      }),
    onStateChange,
  });
}

export function startTikTokImportFlow({
  apiClient,
  url,
  title = "",
  artist = "",
  onStateChange = () => {},
  pollIntervalMs = 1200,
  maxPollAttempts = 180,
}) {
  const check = validateTikTokUrl(url);
  if (!check.valid) {
    const err = new ApiError(check.error, { status: 400 });
    onStateChange({ phase: "ERROR", status: 400, message: err.message, retryAfterSec: null });
    return { promise: Promise.reject(err), cancel: () => {} };
  }

  return runIngestionStateMachine({
    apiClient,
    initialTitle: title.trim() || "TikTok Track",
    initialArtist: artist.trim() || "TikTok Import",
    uploadingMessage: "Iniciando importação do link do TikTok...",
    submitRequest: () =>
      apiClient.importTikTokTrack({
        url: check.value,
        title: title.trim(),
        artist: artist.trim(),
      }),
    onStateChange,
    pollIntervalMs,
    maxPollAttempts,
  });
}
