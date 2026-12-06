/**
 * RESONANTIA — Lógica Pura de Submissão Pós-Partida & Leaderboard (Sprint 7 / Card #5)
 * - Valida player_tag sem login/JWT (^[A-Za-z0-9_-]{2,32}$)
 * - Monta payload 1:1 com SubmitRunRequest.java
 * - Envia POST /api/tracks/{sha256}/runs e atualiza GET /api/tracks/{sha256}/leaderboard
 * - Sincroniza faixas CC0 sob demanda com a API local (habilitando ranking vivo em demos).
 */

import { ApiError, validatePlayerTag } from "./api-client.js";
import { startTrackUploadFlow } from "./upload-flow.js";

export function buildSubmitRunPayload(playerTag, runSummary) {
  const tagCheck = validatePlayerTag(playerTag);
  if (!tagCheck.valid) {
    throw new ApiError(tagCheck.error, { status: 400 });
  }
  if (!runSummary || typeof runSummary !== "object") {
    throw new ApiError("Resumo da partida indisponível.", { status: 400 });
  }
  const accuracy = Math.max(0, Math.min(100, Number(runSummary.accuracy || 0)));
  return {
    playerTag: tagCheck.value,
    score: Math.max(0, Math.round(Number(runSummary.score || 0))),
    accuracy: Number(accuracy.toFixed(2)),
    maxCombo: Math.max(0, Math.round(Number(runSummary.maxCombo || 0))),
    perfectCount: Math.max(0, Math.round(Number(runSummary.perfectCount || 0))),
    greatCount: Math.max(0, Math.round(Number(runSummary.greatCount || 0))),
    offBeatCount: Math.max(0, Math.round(Number(runSummary.offBeatCount || 0))),
    telemetryJson:
      runSummary.telemetryJson && typeof runSummary.telemetryJson === "object"
        ? runSummary.telemetryJson
        : {},
  };
}

export async function submitRunAndRefresh({
  apiClient,
  sha256,
  playerTag,
  runSummary,
  pageSize = 20,
}) {
  const payload = buildSubmitRunPayload(playerTag, runSummary);
  const subRes = await apiClient.submitRun(sha256, payload);
  const lbRes = await apiClient.getLeaderboard(sha256, { page: 0, size: pageSize });
  return {
    submission: subRes.data,
    rateLimit: subRes.rateLimit,
    leaderboard: lbRes.data,
    cacheStatus: lbRes.cacheStatus,
    elapsedMs: lbRes.elapsedMs,
  };
}

export async function syncDemoTrackToApi({
  apiClient,
  track,
  fetchImpl = (...args) => globalThis.fetch(...args),
  onStateChange = () => {},
}) {
  if (!track || !track.sha256 || !track.audio_url) {
    throw new ApiError("Metadados da faixa demo incompletos para sincronização.", { status: 400 });
  }

  const meta = await apiClient.getTrackMetadata(track.sha256);
  if (meta.exists && meta.data?.hasChart) {
    return { alreadySynced: true, trackSha256: track.sha256 };
  }

  onStateChange({ phase: "SYNC_DOWNLOAD", message: "Preparando áudio CC0 para ingestão na API local..." });
  const audioResp = await fetchImpl(track.audio_url, { cache: "no-store" });
  if (!audioResp.ok) {
    throw new ApiError(`Falha ao ler áudio demo (${audioResp.status}).`, { status: audioResp.status });
  }
  const blob = await audioResp.blob();
  const filename = track.audio_url.split("/").pop() || `${track.id || "demo"}.mp3`;
  const fileObj =
    typeof File === "function"
      ? new File([blob], filename, { type: blob.type || "audio/mpeg" })
      : Object.assign(blob, { name: filename });

  const flow = startTrackUploadFlow({
    apiClient,
    file: fileObj,
    title: track.title || "",
    artist: track.artist || "",
    onStateChange,
  });
  await flow.promise;
  return { alreadySynced: false, trackSha256: track.sha256 };
}
