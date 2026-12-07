/**
 * RESONANTIA — Transformação e validação pura de métricas reais (benchmarks.v1.json)
 * Sem dependências de DOM; 100% testável via node:test.
 */

export const BENCHMARKS_DATA_URL = "./assets/benchmarks/benchmarks.v1.json";

function finiteOrZero(value) {
  const num = Number(value);
  return Number.isFinite(num) ? num : 0;
}

export function formatNumber(value, decimals = 2) {
  const num = Number(value);
  if (!Number.isFinite(num)) {
    return "0";
  }
  const safeDecimals = Math.max(0, Math.min(6, Math.trunc(decimals)));
  const negative = num < 0;
  const fixed = Math.abs(num).toFixed(safeDecimals);
  const [intPart, fracPart] = fixed.split(".");
  const groupedInt = intPart.replace(/\B(?=(\d{3})+(?!\d))/g, ".");
  const formatted = fracPart !== undefined ? `${groupedInt},${fracPart}` : groupedInt;
  return negative && Number(fixed) !== 0 ? `-${formatted}` : formatted;
}

export function formatMs(value, decimals = 2) {
  return `${formatNumber(value, decimals)} ms`;
}

export function formatPercent(rate01, decimals = 1) {
  return `${formatNumber(finiteOrZero(rate01) * 100, decimals)}%`;
}

export function formatF1(value) {
  return formatNumber(value, 3);
}

export function formatUtcTimestamp(isoString) {
  if (typeof isoString !== "string" || !isoString.trim()) {
    return "Data indisponível";
  }
  const parsed = new Date(isoString);
  if (Number.isNaN(parsed.getTime())) {
    return isoString;
  }
  const pad = (n) => String(n).padStart(2, "0");
  return `${pad(parsed.getUTCDate())}/${pad(parsed.getUTCMonth() + 1)}/${parsed.getUTCFullYear()} ${pad(parsed.getUTCHours())}:${pad(parsed.getUTCMinutes())} UTC`;
}

export function validateBenchmarksPayload(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    throw new Error("Arquivo de benchmarks inválido ou malformado.");
  }
  if (raw.schema_version !== "1.0") {
    throw new Error(`Versão de schema de benchmarks não suportada: ${String(raw.schema_version || "ausente")}.`);
  }
  const ml = raw.ml_tcn_v1;
  const k6 = raw.k6;
  if (!ml || typeof ml !== "object" || !k6 || typeof k6 !== "object") {
    throw new Error("Payload de benchmarks incompleto (ml_tcn_v1 ou k6 ausente).");
  }
  if (!Array.isArray(k6.scale_workers?.runs) || k6.scale_workers.runs.length === 0) {
    throw new Error("Payload de benchmarks incompleto (scale_workers.runs ausente).");
  }
  if (!k6.dedup_cache || !k6.leaderboard_stress) {
    throw new Error("Payload de benchmarks incompleto (dedup_cache ou leaderboard_stress ausente).");
  }
  if (!ml.dataset_macro_f1 || !Array.isArray(ml.cpu_latency_detail)) {
    throw new Error("Payload de benchmarks incompleto (métricas ML ausentes).");
  }
  return true;
}

export function buildBenchmarksViewModel(raw) {
  validateBenchmarksPayload(raw);

  const env = raw.environment || {};
  const ml = raw.ml_tcn_v1;
  const k6 = raw.k6;

  const sortedRuns = [...k6.scale_workers.runs].sort(
    (a, b) => finiteOrZero(a.workers) - finiteOrZero(b.workers)
  );
  const maxThroughput = sortedRuns.reduce(
    (max, run) => Math.max(max, finiteOrZero(run.throughput_tracks_per_min)),
    0
  ) || 1;
  const maxWallClock = sortedRuns.reduce(
    (max, run) => Math.max(max, finiteOrZero(run.wall_clock_sec)),
    0
  ) || 1;

  const scaleRuns = sortedRuns.map((run) => {
    const workers = Math.max(1, Math.trunc(finiteOrZero(run.workers)));
    const batchSize = Math.max(1, Math.trunc(finiteOrZero(run.batch_size || k6.scale_workers.batch_size)));
    const completed = Math.max(0, Math.trunc(finiteOrZero(run.completed)));
    const failed = Math.max(0, Math.trunc(finiteOrZero(run.failed)));
    const throughput = finiteOrZero(run.throughput_tracks_per_min);
    const wallClockSec = finiteOrZero(run.wall_clock_sec);
    const speedupVs1w = finiteOrZero(run.speedup_vs_1w);
    const distEntries = Object.entries(run.worker_distribution || {}).sort(([a], [b]) =>
      a.localeCompare(b)
    );
    const totalDistributed = distEntries.reduce((sum, [, count]) => sum + finiteOrZero(count), 0) || 1;
    const workerDistribution = distEntries.map(([workerId, count], idx) => {
      const safeCount = Math.max(0, Math.trunc(finiteOrZero(count)));
      return {
        workerId,
        label: `W${idx + 1}`,
        shortId: workerId.replace(/^worker-/, "").slice(0, 6),
        count: safeCount,
        sharePct: Number(((safeCount / totalDistributed) * 100).toFixed(1)),
      };
    });

    return {
      workers,
      label: workers === 1 ? "1 Worker" : `${workers} Workers`,
      batchSize,
      completed,
      failed,
      wallClockSec,
      wallClockBarPct: Number(((wallClockSec / maxWallClock) * 100).toFixed(1)),
      throughputTracksPerMin: throughput,
      throughputBarPct: Number(((throughput / maxThroughput) * 100).toFixed(1)),
      speedupVs1w,
      jobE2eP50Ms: finiteOrZero(run.job_e2e_p50_ms),
      jobE2eP95Ms: finiteOrZero(run.job_e2e_p95_ms),
      workerCpuP50Ms: finiteOrZero(run.worker_processing_p50_ms),
      workerCpuP95Ms: finiteOrZero(run.worker_processing_p95_ms),
      xpendingAfter: Math.max(0, Math.trunc(finiteOrZero(run.xpending_after))),
      dlqAfter: Math.max(0, Math.trunc(finiteOrZero(run.dlq_after))),
      workerDistribution,
    };
  });

  const bestScaleRun = scaleRuns[scaleRuns.length - 1];
  const baseScaleRun = scaleRuns[0];

  const dedup = k6.dedup_cache;
  const dedupCache = {
    vus: Math.trunc(finiteOrZero(dedup.vus)),
    totalDedupUploads: Math.trunc(finiteOrZero(dedup.total_dedup_uploads)),
    uploadP50Ms: finiteOrZero(dedup.upload_p50_ms),
    uploadP95Ms: finiteOrZero(dedup.upload_p95_ms),
    uploadMaxMs: finiteOrZero(dedup.upload_max_ms),
    cacheHitRate: finiteOrZero(dedup.cache_hit_rate),
    chartVus: Math.trunc(finiteOrZero(dedup.chart_vus)),
    chartHitP50Ms: finiteOrZero(dedup.chart_hit_p50_ms),
    chartHitP95Ms: finiteOrZero(dedup.chart_hit_p95_ms),
    chartCacheHitRate: finiteOrZero(dedup.chart_cache_hit_rate),
    duplicateJobsCreated: Math.trunc(finiteOrZero(dedup.duplicate_jobs_created)),
    httpReqFailedRate: finiteOrZero(dedup.http_req_failed_rate),
  };

  const lb = k6.leaderboard_stress;
  const leaderboardStress = {
    peakReadVus: Math.trunc(finiteOrZero(lb.peak_read_vus)),
    totalRequests: Math.trunc(finiteOrZero(lb.total_requests)),
    requestsPerSec: finiteOrZero(lb.requests_per_sec),
    readP50Ms: finiteOrZero(lb.read_p50_ms),
    readP95Ms: finiteOrZero(lb.read_p95_ms),
    readSuccessRate: finiteOrZero(lb.read_success_rate),
    readCacheHitRate: finiteOrZero(lb.read_cache_hit_rate),
    write201Count: Math.trunc(finiteOrZero(lb.write_201_count)),
    write201P95Ms: finiteOrZero(lb.write_201_p95_ms),
    rateLimit429Count: Math.trunc(finiteOrZero(lb.rate_limit_429_count)),
    rateLimit429P95Ms: finiteOrZero(lb.rate_limit_429_p95_ms),
    unexpectedErrors: Math.trunc(finiteOrZero(lb.unexpected_errors)),
  };

  const byDs = ml.by_dataset || {};
  const datasetSpecs = [
    { key: "ballroom", label: "Ballroom" },
    { key: "gtzan", label: "GTZAN" },
    { key: "synthetic", label: "Sintético" },
  ];
  const datasets = datasetSpecs
    .filter((spec) => byDs[spec.key])
    .map((spec) => {
      const entry = byDs[spec.key];
      const beatF1 = finiteOrZero(entry.beat?.macro_f1);
      const downbeatF1 = finiteOrZero(entry.downbeat?.macro_f1);
      const onsetF1 = entry.onset ? finiteOrZero(entry.onset.macro_f1) : null;
      return {
        key: spec.key,
        label: spec.label,
        numTracks: Math.trunc(finiteOrZero(entry.beat?.num_tracks)),
        beatF1,
        beatPct: Number((beatF1 * 100).toFixed(1)),
        beatMaeMs: finiteOrZero(entry.beat?.mean_abs_error_ms),
        downbeatF1,
        downbeatPct: Number((downbeatF1 * 100).toFixed(1)),
        downbeatMaeMs: finiteOrZero(entry.downbeat?.mean_abs_error_ms),
        onsetF1,
        onsetPct: onsetF1 !== null ? Number((onsetF1 * 100).toFixed(1)) : null,
        onsetMaeMs: entry.onset ? finiteOrZero(entry.onset.mean_abs_error_ms) : null,
      };
    });

  const sortedCpu = [...ml.cpu_latency_detail].sort(
    (a, b) => finiteOrZero(a.num_threads) - finiteOrZero(b.num_threads)
  );
  const maxCpuEndToEnd = sortedCpu.reduce(
    (max, item) => Math.max(max, finiteOrZero(item.end_to_end_mean_ms)),
    0
  ) || 1;

  const cpuLatencyDetail = sortedCpu.map((row) => {
    const logMelMs = finiteOrZero(row.log_mel_mean_ms);
    const inferenceMs = finiteOrZero(row.inference_mean_ms);
    const postprocessMs = finiteOrZero(row.postprocess_mean_ms);
    const endToEndMeanMs = finiteOrZero(row.end_to_end_mean_ms) || logMelMs + inferenceMs + postprocessMs;
    const total = logMelMs + inferenceMs + postprocessMs || 1;
    const logMelPct = Number(((logMelMs / total) * 100).toFixed(1));
    const inferencePct = Number(((inferenceMs / total) * 100).toFixed(1));
    const postprocessPct = Number(Math.max(0, 100 - logMelPct - inferencePct).toFixed(1));

    return {
      numThreads: Math.max(1, Math.trunc(finiteOrZero(row.num_threads))),
      logMelMs,
      inferenceMs,
      postprocessMs,
      endToEndMeanMs,
      endToEndP95Ms: finiteOrZero(row.end_to_end_p95_ms),
      totalBarPct: Number(((endToEndMeanMs / maxCpuEndToEnd) * 100).toFixed(1)),
      logMelPct,
      inferencePct,
      postprocessPct,
      realtimeFactor: finiteOrZero(row.realtime_factor),
      speedupVs1t: finiteOrZero(row.speedup_vs_1t),
    };
  });

  const fastestCpu = cpuLatencyDetail[cpuLatencyDetail.length - 1] || {
    numThreads: 4,
    endToEndMeanMs: finiteOrZero(ml.cpu_latency_3min_ms?.threads_4),
    realtimeFactor: 0,
  };

  const mlModel = {
    modelVersion: String(ml.model_version || "resonantia_tcn_v1"),
    modelFile: String(ml.model_file || "worker/models/resonantia_tcn_v1.pt"),
    modelSha256Short: String(ml.model_sha256 || "").slice(0, 12),
    modelSizeMb: finiteOrZero(ml.model_size_mb),
    totalParameters: Math.trunc(finiteOrZero(ml.total_parameters)),
    receptiveFieldSec: finiteOrZero(ml.receptive_field_sec),
    macroF1: {
      beat: finiteOrZero(ml.dataset_macro_f1.beat),
      downbeat: finiteOrZero(ml.dataset_macro_f1.downbeat),
      onset: finiteOrZero(ml.dataset_macro_f1.onset),
    },
    datasets,
    cpuLatencyDetail,
  };

  const headlineKpis = [
    {
      id: "scale",
      label: `Escala Horizontal (${bestScaleRun.workers} Workers)`,
      value: `${formatNumber(bestScaleRun.speedupVs1w, 2)}×`,
      detail: `${formatNumber(bestScaleRun.throughputTracksPerMin, 1)} vs ${formatNumber(baseScaleRun.throughputTracksPerMin, 1)} faixas/min`,
      tone: "emerald",
    },
    {
      id: "dedup",
      label: `Cache SHA-256 (${dedupCache.vus} VUs)`,
      value: formatMs(dedupCache.uploadP95Ms),
      detail: `p95 · ${formatPercent(dedupCache.cacheHitRate, 0)} cache hit · ${dedupCache.duplicateJobsCreated} duplicados`,
      tone: "sapphire",
    },
    {
      id: "leaderboard",
      label: `Rankings ZSET (${leaderboardStress.peakReadVus} VUs)`,
      value: formatMs(leaderboardStress.readP95Ms),
      detail: `${formatNumber(leaderboardStress.requestsPerSec, 0)} req/s · ${leaderboardStress.rateLimit429Count} bloqueios 429`,
      tone: "brass",
    },
    {
      id: "pytorch",
      label: `PyTorch TCN (${formatNumber(mlModel.modelSizeMb, 2)} MB)`,
      value: formatF1(mlModel.macroF1.beat),
      detail: `Beat F1 · ${formatMs(fastestCpu.endToEndMeanMs, 0)} p/ 3 min (${fastestCpu.numThreads}T)`,
      tone: "crimson",
    },
  ];

  return {
    meta: {
      generatedAtUtc: String(raw.generated_at_utc || ""),
      generatedAtLabel: formatUtcTimestamp(raw.generated_at_utc),
      hostLogicalCpus: Math.trunc(finiteOrZero(env.host_logical_cpus)),
      torchNumThreads: Math.trunc(finiteOrZero(env.torch_num_threads || 2)),
      scaleTrackDurationSec: Math.trunc(finiteOrZero(env.scale_track_duration_sec || k6.scale_workers.track_duration_sec)),
      targetProxy: String(env.target_proxy || "http://web:80/api"),
      k6Image: String(env.k6_image || "grafana/k6:latest"),
      batchSize: Math.trunc(finiteOrZero(k6.scale_workers.batch_size)),
    },
    headlineKpis,
    scaleRuns,
    dedupCache,
    leaderboardStress,
    mlModel,
  };
}

export async function fetchBenchmarksData({
  url = BENCHMARKS_DATA_URL,
  fetchImpl = (...args) => globalThis.fetch(...args),
} = {}) {
  const response = await fetchImpl(url, {
    method: "GET",
    headers: { Accept: "application/json" },
    cache: "no-store",
  });
  if (!response || !response.ok) {
    const status = response ? response.status : "network";
    throw new Error(`Falha ao carregar métricas de desempenho (HTTP ${status}).`);
  }
  const raw = await response.json();
  return buildBenchmarksViewModel(raw);
}
