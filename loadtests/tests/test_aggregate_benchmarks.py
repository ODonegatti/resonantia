"""Testes unitários do agregador real de benchmarks (`aggregate_benchmarks.py`)."""

from __future__ import annotations

import importlib.util
from pathlib import Path

MODULE_PATH = Path(__file__).resolve().parents[1] / "scripts" / "aggregate_benchmarks.py"
SPEC = importlib.util.spec_from_file_location("aggregate_benchmarks", MODULE_PATH)
assert SPEC is not None and SPEC.loader is not None
MOD = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MOD)


def _sample_ml_eval() -> dict:
    return {
        "model": {
            "model_version": "resonantia_tcn_v1",
            "model_file": "worker/models/resonantia_tcn_v1.pt",
            "model_sha256": "abc123",
            "model_size_mb": 1.4943,
            "architecture": {"total_parameters": 358979, "receptive_field_seconds": 23.84},
        },
        "evaluation": {
            "test": {
                "dataset_macro_f1_by_head": {
                    "beat": 0.9078,
                    "downbeat": 0.7369,
                    "onset": 0.9990,
                },
                "by_dataset": {
                    "ballroom": {
                        "beat": {"macro_f1": 0.9159, "mean_abs_error_ms": 9.77, "num_tracks": 69},
                    }
                },
            }
        },
        "cpu_latency_benchmark": {
            "results_by_threads": [
                {
                    "num_threads": 1,
                    "log_mel": {"mean_ms": 191.9},
                    "inference": {"mean_ms": 822.2},
                    "postprocess": {"mean_ms": 57.0},
                    "end_to_end": {"mean_ms": 1071.1, "p95_ms": 1083.4},
                    "realtime_factor": 168.05,
                    "speedup_vs_1t_end_to_end": 1.0,
                },
                {
                    "num_threads": 2,
                    "log_mel": {"mean_ms": 119.6},
                    "inference": {"mean_ms": 483.8},
                    "postprocess": {"mean_ms": 59.6},
                    "end_to_end": {"mean_ms": 662.9, "p95_ms": 681.2},
                    "realtime_factor": 271.52,
                    "speedup_vs_1t_end_to_end": 1.62,
                },
                {
                    "num_threads": 4,
                    "log_mel": {"mean_ms": 91.3},
                    "inference": {"mean_ms": 322.8},
                    "postprocess": {"mean_ms": 58.0},
                    "end_to_end": {"mean_ms": 472.1, "p95_ms": 491.5},
                    "realtime_factor": 381.31,
                    "speedup_vs_1t_end_to_end": 2.27,
                },
            ]
        },
    }


def _sample_scale_run(workers: int, wall_ms: float) -> dict:
    return {
        "worker_replicas": workers,
        "batch_size": 12,
        "state": {"testRunDurationMs": wall_ms},
        "metrics": {
            "jobs_completed": {"values": {"count": 12}},
            "jobs_failed": {"values": {"count": 0}},
            "job_e2e_ms": {"values": {"med": 500.0, "p(95)": 850.0}},
            "worker_processing_ms": {"values": {"med": 410.0, "p(95)": 520.0}},
        },
    }


def test_build_consolidated_benchmarks_computes_speedups_and_renders_markdown() -> None:
    consolidated = MOD.build_consolidated_benchmarks(
        ml_eval=_sample_ml_eval(),
        scale_runs_raw=[
            _sample_scale_run(1, 6000.0),
            _sample_scale_run(2, 3200.0),
            _sample_scale_run(4, 1800.0),
        ],
        scale_meta_by_workers={
            "1": {"wall_clock_ms": 6000, "xpending_after": 0, "dlq_after": 0},
            "2": {"wall_clock_ms": 3200, "xpending_after": 0, "dlq_after": 0},
            "4": {"wall_clock_ms": 1800, "xpending_after": 0, "dlq_after": 0},
            "dedup_meta": {"duplicate_jobs_created": 0},
        },
        dedup_raw={
            "dedup_vus": 200,
            "dedup_iterations_per_vu": 2,
            "chart_vus": 100,
            "metrics": {
                "dedup_upload_ms": {"values": {"count": 400, "med": 6.4, "p(95)": 14.2, "max": 22.0}},
                "dedup_cache_hit_rate": {"values": {"rate": 1.0}},
                "chart_hit_ms": {"values": {"med": 3.1, "p(95)": 9.8}},
                "chart_cache_hit_rate": {"values": {"rate": 1.0}},
                "http_req_failed": {"values": {"rate": 0.0}},
            },
        },
        leaderboard_raw={
            "peak_read_vus": 300,
            "metrics": {
                "http_reqs": {"values": {"count": 15420, "rate": 514.0}},
                "leaderboard_read_ms": {"values": {"med": 5.2, "p(95)": 18.7}},
                "leaderboard_read_success_rate": {"values": {"rate": 1.0}},
                "leaderboard_cache_hit_rate": {"values": {"rate": 1.0}},
                "runs_created_201": {"values": {"count": 30}},
                "run_write_201_ms": {"values": {"p(95)": 21.4}},
                "runs_rate_limited_429": {"values": {"count": 45}},
                "run_ratelimit_429_ms": {"values": {"p(95)": 4.1}},
                "runs_unexpected_errors": {"values": {"count": 0}},
            },
        },
        environment={"host_os": "Windows", "torch_num_threads": 2, "scale_track_duration_sec": 120},
        generated_at_utc="2026-12-06T20:00:00Z",
    )

    runs = consolidated["k6"]["scale_workers"]["runs"]
    assert [r["workers"] for r in runs] == [1, 2, 4]
    assert runs[0]["speedup_vs_1w"] == 1.0
    assert runs[1]["speedup_vs_1w"] == 1.88
    assert runs[2]["speedup_vs_1w"] == 3.33
    assert consolidated["k6"]["dedup_cache"]["upload_p95_ms"] == 14.2
    assert consolidated["k6"]["leaderboard_stress"]["rate_limit_429_count"] == 45

    md = MOD.render_markdown_report(consolidated)
    assert "3.33x" in md
    assert "14.20" in md
    assert "429 Too Many Requests" in md
