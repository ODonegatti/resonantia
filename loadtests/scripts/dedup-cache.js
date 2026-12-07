import http from "k6/http";
import { check, sleep } from "k6";
import { Rate, Trend } from "k6/metrics";

/**
 * RESONANTIA — Cenário k6 #2: Deduplicação SHA-256 & Cache-Aside sob 200 VUs Concorrentes
 * - setup(): aquece 1 faixa até COMPLETED e faz warmup leve da JVM/Redis
 * - dedup_upload_burst: 200 VUs concorrentes reenviando a mesma faixa (POST /api/tracks)
 *   -> valida 100% HTTP 200 OK, deduplicated=true, cacheHit=true e p95 < 25ms
 * - chart_cache_hit: 100 VUs lendo GET /api/tracks/{sha256}/chart
 *   -> valida 100% HTTP 200 OK, X-Cache: HIT e p95 < 20ms.
 */

const BASE_URL = (__ENV.BASE_URL || "http://web:80/api").replace(/\/+$/, "");
const DEDUP_VUS = Number(__ENV.DEDUP_VUS || "200");
const DEDUP_ITERS_PER_VU = Number(__ENV.DEDUP_ITERS_PER_VU || "2");
const CHART_VUS = Number(__ENV.CHART_VUS || "100");
const SUMMARY_OUT = __ENV.SUMMARY_OUT || "/loadtests/results/dedup-cache.json";

const SAMPLE_BYTES = open("/loadtests/fixtures/dedup_sample.mp3", "b");

const dedupUploadMs = new Trend("dedup_upload_ms", true);
const chartHitMs = new Trend("chart_hit_ms", true);
const dedupCacheHitRate = new Rate("dedup_cache_hit_rate");
const chartCacheHitRate = new Rate("chart_cache_hit_rate");

export const options = {
  scenarios: {
    dedup_upload_burst: {
      executor: "ramping-vus",
      exec: "runDedupUpload",
      startVUs: 20,
      stages: [
        { duration: "2s", target: DEDUP_VUS },
        { duration: "6s", target: DEDUP_VUS },
        { duration: "1s", target: 0 },
      ],
      gracefulRampDown: "2s",
    },
    chart_cache_hit: {
      executor: "constant-vus",
      exec: "runChartRead",
      vus: CHART_VUS,
      duration: "10s",
      startTime: "11s",
    },
  },
  thresholds: {
    http_req_failed: ["rate==0"],
    dedup_cache_hit_rate: ["rate==1"],
    chart_cache_hit_rate: ["rate==1"],
    dedup_upload_ms: ["p(95)<25"],
    chart_hit_ms: ["p(95)<20"],
  },
};

export function setup() {
  const initial = http.post(
    `${BASE_URL}/tracks`,
    {
      file: http.file(SAMPLE_BYTES, "dedup_sample.mp3", "audio/mpeg"),
      title: "Dedup Cache Benchmark",
      artist: "k6 LoadTest",
    },
    { tags: { op: "setup_ingest" } }
  );

  if (initial.status !== 200 && initial.status !== 202) {
    throw new Error(`Setup upload falhou com HTTP ${initial.status}: ${initial.body}`);
  }
  const data = initial.json();
  const sha256 = data.trackSha256;

  if (initial.status === 202 && data.jobId) {
    const deadline = Date.now() + 60000;
    let done = false;
    while (Date.now() < deadline) {
      const poll = http.get(`${BASE_URL}/jobs/${data.jobId}`, { tags: { op: "setup_poll" } });
      if (poll.status === 200 && poll.json().status === "COMPLETED") {
        done = true;
        break;
      }
      sleep(0.08);
    }
    if (!done) {
      throw new Error("Timeout aguardando setup track completar no worker.");
    }
  }

  // Warmup de JIT da JVM + conexões keep-alive (fora das métricas de cenário)
  for (let i = 0; i < 15; i += 1) {
    http.post(
      `${BASE_URL}/tracks`,
      { file: http.file(SAMPLE_BYTES, "dedup_sample.mp3", "audio/mpeg") },
      { tags: { op: "warmup_upload" } }
    );
    http.get(`${BASE_URL}/tracks/${sha256}/chart`, { tags: { op: "warmup_chart" } });
  }

  return { sha256 };
}

export function runDedupUpload() {
  const res = http.post(
    `${BASE_URL}/tracks`,
    {
      file: http.file(SAMPLE_BYTES, "dedup_sample.mp3", "audio/mpeg"),
      title: "Dedup Cache Benchmark",
      artist: "k6 LoadTest",
    },
    { tags: { op: "dedup_upload" } }
  );

  dedupUploadMs.add(res.timings.duration);
  let isCacheHit = false;
  if (res.status === 200) {
    const body = res.json();
    isCacheHit = Boolean(body.deduplicated) && Boolean(body.cacheHit) && body.status === "COMPLETED";
  }
  dedupCacheHitRate.add(isCacheHit);

  check(res, {
    "dedup status 200 OK": (r) => r.status === 200,
    "dedup cacheHit=true": () => isCacheHit,
  });
  sleep(0.25);
}

export function runChartRead(data) {
  const res = http.get(`${BASE_URL}/tracks/${data.sha256}/chart`, {
    tags: { op: "chart_hit" },
  });
  chartHitMs.add(res.timings.duration);
  const xCache = res.headers["X-Cache"] || res.headers["x-cache"] || "";
  const isHit = res.status === 200 && xCache === "HIT";
  chartCacheHitRate.add(isHit);

  check(res, {
    "chart status 200 OK": (r) => r.status === 200,
    "chart X-Cache HIT": () => isHit,
  });
  sleep(0.06);
}

export function handleSummary(data) {
  const enriched = {
    scenario: "dedup-cache",
    dedup_vus: DEDUP_VUS,
    dedup_iterations_per_vu: DEDUP_ITERS_PER_VU,
    chart_vus: CHART_VUS,
    base_url: BASE_URL,
    generated_at_utc: new Date().toISOString(),
    state: data.state,
    metrics: data.metrics,
  };
  return {
    [SUMMARY_OUT]: JSON.stringify(enriched, null, 2),
  };
}
