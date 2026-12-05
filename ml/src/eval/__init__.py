"""Pós-processamento, métricas MIR F1 (±70 ms), benchmarks CPU e release TorchScript."""

from __future__ import annotations

from resonantia_ml.eval.benchmark import (
    CPUBenchmarkReport,
    DEFAULT_BENCHMARK_DURATION_SEC,
    DEFAULT_BENCHMARK_THREADS,
    StageLatencyStats,
    ThreadBenchmarkResult,
    benchmark_cpu_latency,
)
from resonantia_ml.eval.metrics import (
    DEFAULT_TOLERANCE_MS,
    DEFAULT_TRIM_START_MS,
    CalibrationObjective,
    CalibrationResult,
    EventMatchResult,
    HeadEvaluationSummary,
    SplitEvaluationReport,
    TrackPrediction,
    calibrate_thresholds_on_predictions,
    collect_split_predictions,
    evaluate_predictions,
    match_events_with_tolerance,
)
from resonantia_ml.eval.postprocess import (
    DEFAULT_FRAME_DURATION_SEC,
    HeadPeakConfig,
    PostProcessConfig,
    pick_peaks_1d,
    pick_peaks_multihead,
    smooth_probabilities,
)
from resonantia_ml.eval.release import (
    DEFAULT_PARITY_LENGTHS,
    DEFAULT_PARITY_TOLERANCE,
    META_SCHEMA_VERSION,
    ParityCheckReport,
    ReleaseConfig,
    export_and_evaluate_release,
    verify_torchscript_parity,
)

__all__ = [
    "CPUBenchmarkReport",
    "CalibrationObjective",
    "CalibrationResult",
    "DEFAULT_BENCHMARK_DURATION_SEC",
    "DEFAULT_BENCHMARK_THREADS",
    "DEFAULT_FRAME_DURATION_SEC",
    "DEFAULT_PARITY_LENGTHS",
    "DEFAULT_PARITY_TOLERANCE",
    "DEFAULT_TOLERANCE_MS",
    "DEFAULT_TRIM_START_MS",
    "EventMatchResult",
    "HeadEvaluationSummary",
    "HeadPeakConfig",
    "META_SCHEMA_VERSION",
    "ParityCheckReport",
    "PostProcessConfig",
    "ReleaseConfig",
    "SplitEvaluationReport",
    "StageLatencyStats",
    "ThreadBenchmarkResult",
    "TrackPrediction",
    "benchmark_cpu_latency",
    "calibrate_thresholds_on_predictions",
    "collect_split_predictions",
    "evaluate_predictions",
    "export_and_evaluate_release",
    "match_events_with_tolerance",
    "pick_peaks_1d",
    "pick_peaks_multihead",
    "smooth_probabilities",
    "verify_torchscript_parity",
]
