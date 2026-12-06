import http from "k6/http";
import { check, sleep } from "k6";
import { Counter, Rate, Trend } from "k6/metrics";

/**
 * RESONANTIA — Cenário k6 #1: Escalabilidade Horizontal de Workers PyTorch (1 vs 2 vs 4)
 * Envia rajada simultânea de N faixas MP3 distintas (120s cada) via Nginx -> API -> Redis Streams -> Workers,
 * acompanhando cada job via GET /api/jobs/{jobId} até COMPLETED e medindo:
 *   - makespan de parede total (wall_clock_sec)
 *   - throughput em faixas/minuto
 *   - latência E2E por faixa (upload -> COMPLETED)
 *   - processingMs real reportado pelo worker PyTorch CPU.
 */

const BASE_URL = (__ENV.BASE_URL || "http://web:80/api").replace(/\/+$/, "");
const WORKER_REPLICAS = Number(__ENV.WORKER_REPLICAS || "1");
const BATCH_SIZE = Math.min(12, Math.max(1, Number(__ENV.BATCH_SIZE || "12")));
const POLL_INTERVAL_SEC = Number(__ENV.POLL_INTERVAL_SEC || "0.08");
const JOB_TIMEOUT_SEC = Number(__ENV.JOB_TIMEOUT_SEC || "120");
const SUMMARY_OUT = __ENV.SUMMARY_OUT || `/loadtests/results/scale-workers-${WORKER_REPLICAS}w.json`;

const FIXTURES = [];
for (let i = 1; i <= BATCH_SIZE; i += 1) {
  const num = String(i).padStart(2, "0");
  const filename = `scale_${num}.mp3`;
  FIXTURES.push({
    index: i,
    filename,
    bytes: open(`/loadtests/fixtures/${filename}`, "b"),
  });
}

const jobE2eMs = new Trend("job_e2e_ms", true);
const workerProcessingMs = new Trend("worker_processing_ms", true);
const uploadIngestMs = new Trend("upload_ingest_ms", true);
const jobsCompleted = new Counter("jobs_completed");
const jobsFailed = new Counter("jobs_failed");
const jobCompletionRate = new Rate("job_completion_rate");

export const options = {
  scenarios: {
    scale_burst: {
      executor: "per-vu-iterations",
      vus: BATCH_SIZE,
      iterations: 1,
      maxDuration: "3m",
    },
  },
  thresholds: {
    job_completion_rate: ["rate==1"],
    jobs_failed: ["count==0"],
  },
};

export function setup() {
  const health = http.get(`${BASE_URL}/health`, { tags: { op: "health" } });
  check(health, { "api health 200 UP": (r) => r.status === 200 });
  return { batchStartedAtMs: Date.now() };
}

export default function () {
  const fixture = FIXTURES[(__VU - 1) % FIXTURES.length];
  const tStart = Date.now();

  const uploadRes = http.post(
    `${BASE_URL}/tracks`,
    {
      file: http.file(fixture.bytes, fixture.filename, "audio/mpeg"),
      title: `Scale Track ${fixture.index}`,
      artist: "k6 LoadTest",
    },
    { tags: { op: "upload_track" } }
  );
  uploadIngestMs.add(uploadRes.timings.duration);

  const accepted = check(uploadRes, {
    "upload returned 202 or 200": (r) => r.status === 202 || r.status === 200,
  });
  if (!accepted) {
    jobsFailed.add(1);
    jobCompletionRate.add(false);
    return;
  }

  const body = uploadRes.json();
  if (uploadRes.status === 200 && body.status === "COMPLETED") {
    jobsCompleted.add(1);
    jobCompletionRate.add(true);
    jobE2eMs.add(Date.now() - tStart);
    return;
  }

  const jobId = body.jobId;
  const deadline = Date.now() + JOB_TIMEOUT_SEC * 1000;
  let terminal = null;

  while (Date.now() < deadline) {
    const pollRes = http.get(`${BASE_URL}/jobs/${jobId}`, { tags: { op: "poll_job" } });
    if (pollRes.status === 200) {
      const dto = pollRes.json();
      if (dto.status === "COMPLETED" || dto.status === "FAILED") {
        terminal = dto;
        break;
      }
    }
    sleep(POLL_INTERVAL_SEC);
  }

  const elapsedMs = Date.now() - tStart;
  const ok = terminal !== null && terminal.status === "COMPLETED";
  check(terminal, {
    "job reached COMPLETED": (d) => d !== null && d.status === "COMPLETED",
  });

  if (ok) {
    jobsCompleted.add(1);
    jobCompletionRate.add(true);
    jobE2eMs.add(elapsedMs);
    if (typeof terminal.processingMs === "number") {
      workerProcessingMs.add(terminal.processingMs);
    }
  } else {
    jobsFailed.add(1);
    jobCompletionRate.add(false);
  }
}

export function handleSummary(data) {
  const enriched = {
    scenario: "scale-workers",
    worker_replicas: WORKER_REPLICAS,
    batch_size: BATCH_SIZE,
    base_url: BASE_URL,
    generated_at_utc: new Date().toISOString(),
    state: data.state,
    metrics: data.metrics,
  };
  return {
    [SUMMARY_OUT]: JSON.stringify(enriched, null, 2),
  };
}
