import http from "k6/http";
import { check, sleep } from "k6";
import { Counter, Rate, Trend } from "k6/metrics";

/**
 * RESONANTIA — Cenário k6 #3: Stress de Leaderboard (150-300 VUs) + Escrita de Runs + Rate Limit 429
 * Executa sob RATE_LIMIT_ENABLED=true (RATE_LIMIT_RUNS_PER_MIN=30):
 *   - leaderboard_reads: rampa 0 -> 150 -> 300 VUs consultando GET /leaderboard paginado (Redis ZSET HIT)
 *   - run_writes_and_429: rajada concorrente de 75 POST /runs validando persistência 201 Created
 *     (PostgreSQL + Lua ZSET) E bloqueio real 429 Too Many Requests (RFC 7807 + Retry-After).
 */

const BASE_URL = (__ENV.BASE_URL || "http://web:80/api").replace(/\/+$/, "");
const TRACK_SHA256 = __ENV.TRACK_SHA256 || "";
const PEAK_READ_VUS = Number(__ENV.PEAK_READ_VUS || "300");
const WRITE_ATTEMPTS = Number(__ENV.WRITE_ATTEMPTS || "75");
const SUMMARY_OUT = __ENV.SUMMARY_OUT || "/loadtests/results/leaderboard-stress.json";

const readLatencyMs = new Trend("leaderboard_read_ms", true);
const write201LatencyMs = new Trend("run_write_201_ms", true);
const rateLimit429LatencyMs = new Trend("run_ratelimit_429_ms", true);
const readHitRate = new Rate("leaderboard_cache_hit_rate");
const readSuccessRate = new Rate("leaderboard_read_success_rate");
const runsCreated201 = new Counter("runs_created_201");
const runsRateLimited429 = new Counter("runs_rate_limited_429");
const runsUnexpectedErrors = new Counter("runs_unexpected_errors");

const writeExpectedStatuses = http.expectedStatuses(201, 429);

export const options = {
  scenarios: {
    leaderboard_reads: {
      executor: "ramping-vus",
      exec: "runLeaderboardRead",
      startVUs: 25,
      stages: [
        { duration: "6s", target: Math.round(PEAK_READ_VUS * 0.5) },
        { duration: "10s", target: PEAK_READ_VUS },
        { duration: "8s", target: PEAK_READ_VUS },
        { duration: "4s", target: 0 },
      ],
      gracefulRampDown: "3s",
    },
    run_writes_and_429: {
      executor: "shared-iterations",
      exec: "runWriteAndRateLimit",
      vus: 12,
      iterations: WRITE_ATTEMPTS,
      startTime: "4s",
      maxDuration: "30s",
    },
  },
  thresholds: {
    leaderboard_read_success_rate: ["rate==1"],
    leaderboard_cache_hit_rate: ["rate>0.99"],
    leaderboard_read_ms: ["p(95)<50"],
    runs_created_201: ["count>=20"],
    runs_rate_limited_429: ["count>=20"],
    runs_unexpected_errors: ["count==0"],
  },
};

export function setup() {
  if (!TRACK_SHA256 || TRACK_SHA256.length !== 64) {
    throw new Error("Defina TRACK_SHA256 (64 hex) via env var antes de rodar leaderboard-stress.js.");
  }

  // Warmup inicial para garantir Redis ZSET :warmed ativo via idx_runs_track_player_best
  const warm = http.get(`${BASE_URL}/tracks/${TRACK_SHA256}/leaderboard?page=0&size=20`, {
    tags: { op: "setup_warmup" },
  });
  if (warm.status !== 200) {
    throw new Error(`Warmup leaderboard falhou com HTTP ${warm.status}: ${warm.body}`);
  }
  const second = http.get(`${BASE_URL}/tracks/${TRACK_SHA256}/leaderboard?page=0&size=20`, {
    tags: { op: "setup_warmup_hit" },
  });
  check(second, {
    "warmup ZSET HIT confirmado": (r) =>
      r.status === 200 && (r.headers["X-Cache"] || r.headers["x-cache"]) === "HIT",
  });

  return { sha256: TRACK_SHA256 };
}

export function runLeaderboardRead(data) {
  const page = __ITER % 3;
  const res = http.get(`${BASE_URL}/tracks/${data.sha256}/leaderboard?page=${page}&size=20`, {
    tags: { op: "leaderboard_read" },
  });
  readLatencyMs.add(res.timings.duration);
  const ok = res.status === 200;
  readSuccessRate.add(ok);

  const xCache = res.headers["X-Cache"] || res.headers["x-cache"] || "";
  readHitRate.add(ok && xCache === "HIT");

  check(res, {
    "leaderboard 200 OK": (r) => r.status === 200,
    "leaderboard X-Cache HIT": () => xCache === "HIT",
  });
  sleep(0.02);
}

export function runWriteAndRateLimit(data) {
  const seq = __VU * 1000 + __ITER;
  const payload = JSON.stringify({
    playerTag: `K6_Runner_${seq}`,
    score: 12000 + (seq % 15000),
    accuracy: 92.5,
    maxCombo: 34,
    perfectCount: 40,
    greatCount: 5,
    offBeatCount: 1,
    telemetryJson: {
      rank: "S",
      outcome: "VICTORY",
      trackMode: "FULL_TRACK",
      source: "k6-leaderboard-stress",
    },
  });

  const res = http.post(`${BASE_URL}/tracks/${data.sha256}/runs`, payload, {
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json",
    },
    tags: { op: "run_write" },
    responseCallback: writeExpectedStatuses,
  });

  if (res.status === 201) {
    runsCreated201.add(1);
    write201LatencyMs.add(res.timings.duration);
    const body = res.json();
    check(res, {
      "POST /runs 201 retornou rank valido": () => Number(body.rank) >= 1 && Number(body.bestScore) > 0,
    });
  } else if (res.status === 429) {
    runsRateLimited429.add(1);
    rateLimit429LatencyMs.add(res.timings.duration);
    const retryAfter = Number.parseInt(res.headers["Retry-After"] || res.headers["retry-after"] || "0", 10);
    const contentType = String(res.headers["Content-Type"] || res.headers["content-type"] || "");
    check(res, {
      "429 contem Retry-After >= 1": () => retryAfter >= 1,
      "429 RFC 7807 problem+json": () => contentType.includes("problem+json"),
    });
  } else {
    runsUnexpectedErrors.add(1);
  }
}

export function handleSummary(data) {
  const enriched = {
    scenario: "leaderboard-stress",
    peak_read_vus: PEAK_READ_VUS,
    write_attempts: WRITE_ATTEMPTS,
    base_url: BASE_URL,
    generated_at_utc: new Date().toISOString(),
    state: data.state,
    metrics: data.metrics,
  };
  return {
    [SUMMARY_OUT]: JSON.stringify(enriched, null, 2),
  };
}
