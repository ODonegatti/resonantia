"""Benchmark real de latência em CPU para faixas de 3 minutos (1, 2 e 4 threads).

Mede separadamente cada estágio do pipeline de inferência em `torch.inference_mode()`:
  1. `log_mel`: extração Log-Mel (22.05 kHz, n_fft=1024, hop_length=256, 80 bandas)
  2. `inference`: passagem da ResonantiaTCN (eager ou TorchScript `.pt`) + sigmoid
  3. `postprocess`: peak-picking adaptativo nas 3 cabeças (`beat`, `downbeat`, `onset`)
  4. `end_to_end`: tempo total por faixa de 3 min + fator de tempo real (RTF)
"""

from __future__ import annotations

import argparse
from collections.abc import Sequence
from dataclasses import asdict, dataclass
import json
import math
import os
from pathlib import Path
import platform
import time
from typing import Any

import numpy as np
import torch

from resonantia_ml.data.audio_features import (
    LogMelConfig,
    build_mel_transform,
    extract_log_mel,
)
from resonantia_ml.eval.postprocess import PostProcessConfig, pick_peaks_multihead
from resonantia_ml.models.tcn import ResonantiaTCN
from resonantia_ml.training.train import load_checkpoint

DEFAULT_BENCHMARK_DURATION_SEC: float = 180.0
DEFAULT_BENCHMARK_THREADS: tuple[int, ...] = (1, 2, 4)


@dataclass(frozen=True, slots=True)
class StageLatencyStats:
    """Estatísticas de latência (em milissegundos) de um estágio medido."""

    mean_ms: float
    p50_ms: float
    p95_ms: float
    min_ms: float
    max_ms: float

    def to_dict(self) -> dict[str, float]:
        return asdict(self)


@dataclass(frozen=True, slots=True)
class ThreadBenchmarkResult:
    """Resultado completo do benchmark para uma configuração de threads CPU."""

    num_threads: int
    warmup_runs: int
    measured_runs: int
    log_mel: StageLatencyStats
    inference: StageLatencyStats
    postprocess: StageLatencyStats
    end_to_end: StageLatencyStats
    realtime_factor: float

    def to_dict(self) -> dict[str, Any]:
        return {
            "num_threads": self.num_threads,
            "warmup_runs": self.warmup_runs,
            "measured_runs": self.measured_runs,
            "log_mel": self.log_mel.to_dict(),
            "inference": self.inference.to_dict(),
            "postprocess": self.postprocess.to_dict(),
            "end_to_end": self.end_to_end.to_dict(),
            "realtime_factor": self.realtime_factor,
        }


@dataclass(frozen=True, slots=True)
class CPUBenchmarkReport:
    """Relatório estruturado do benchmark real de latência CPU."""

    audio_duration_sec: float
    sample_rate: int
    hop_length: int
    num_samples: int
    num_frames: int
    model_format: str
    model_path: str | None
    torch_version: str
    cpu_count: int
    platform: str
    results_by_threads: list[ThreadBenchmarkResult]

    def to_dict(self) -> dict[str, Any]:
        return {
            "audio_duration_sec": self.audio_duration_sec,
            "sample_rate": self.sample_rate,
            "hop_length": self.hop_length,
            "num_samples": self.num_samples,
            "num_frames": self.num_frames,
            "model_format": self.model_format,
            "model_path": self.model_path,
            "torch_version": self.torch_version,
            "cpu_count": self.cpu_count,
            "platform": self.platform,
            "results_by_threads": [r.to_dict() for r in self.results_by_threads],
        }


def _summarize_ms(samples_ms: Sequence[float]) -> StageLatencyStats:
    arr = np.asarray(samples_ms, dtype=np.float64)
    return StageLatencyStats(
        mean_ms=round(float(np.mean(arr)), 3),
        p50_ms=round(float(np.percentile(arr, 50)), 3),
        p95_ms=round(float(np.percentile(arr, 95)), 3),
        min_ms=round(float(np.min(arr)), 3),
        max_ms=round(float(np.max(arr)), 3),
    )


def _predict_proba(
    model: torch.nn.Module | torch.jit.ScriptModule,
    log_mel_batch: torch.Tensor,
) -> torch.Tensor:
    if hasattr(model, "predict_proba"):
        return model.predict_proba(log_mel_batch)  # type: ignore[operator]
    return torch.sigmoid(model(log_mel_batch))


def benchmark_cpu_latency(
    model: torch.nn.Module | torch.jit.ScriptModule,
    *,
    audio_duration_sec: float = DEFAULT_BENCHMARK_DURATION_SEC,
    threads_list: Sequence[int] = DEFAULT_BENCHMARK_THREADS,
    warmup_runs: int = 2,
    measured_runs: int = 5,
    mel_config: LogMelConfig | None = None,
    postprocess_config: PostProcessConfig | None = None,
    seed: int = 42,
    model_format: str = "torchscript",
    model_path: str | None = None,
) -> CPUBenchmarkReport:
    """Executa benchmark real de latência CPU em 1, 2 e 4 threads para faixa de 3 min."""
    if not math.isfinite(audio_duration_sec) or audio_duration_sec <= 0.0:
        raise ValueError(f"audio_duration_sec deve ser > 0; recebido: {audio_duration_sec}")
    if not threads_list or any(int(t) < 1 for t in threads_list):
        raise ValueError(f"threads_list deve conter inteiros >= 1; recebido: {threads_list}")
    if warmup_runs < 0:
        raise ValueError(f"warmup_runs deve ser >= 0; recebido: {warmup_runs}")
    if measured_runs < 1:
        raise ValueError(f"measured_runs deve ser >= 1; recebido: {measured_runs}")

    cfg = mel_config if mel_config is not None else LogMelConfig()
    pp_cfg = postprocess_config if postprocess_config is not None else PostProcessConfig()

    num_samples = max(cfg.n_fft, int(round(audio_duration_sec * cfg.sample_rate)))
    gen = torch.Generator(device="cpu").manual_seed(seed)
    waveform = torch.randn((1, num_samples), generator=gen, dtype=torch.float32) * 0.1
    mel_transform = build_mel_transform(cfg)

    # Descobre número exato de frames Log-Mel para metadados do relatório
    preview_mel = extract_log_mel(waveform, cfg, mel_transform=mel_transform)
    num_frames = int(preview_mel.shape[-1])

    was_training = bool(getattr(model, "training", False))
    prev_threads = int(torch.get_num_threads())
    model.eval()
    results: list[ThreadBenchmarkResult] = []

    try:
        with torch.inference_mode():
            for raw_threads in threads_list:
                n_threads = int(raw_threads)
                torch.set_num_threads(n_threads)

                # Warmup fora da janela medida (aquece allocators/MKL-DNN/oneDNN)
                for _ in range(warmup_runs):
                    lm = extract_log_mel(waveform, cfg, mel_transform=mel_transform)
                    pr = _predict_proba(model, lm.unsqueeze(0))[0]
                    pick_peaks_multihead(pr, pp_cfg, mel_config=cfg)

                mel_times: list[float] = []
                inf_times: list[float] = []
                pp_times: list[float] = []
                e2e_times: list[float] = []

                for _ in range(measured_runs):
                    t0 = time.perf_counter()
                    lm = extract_log_mel(waveform, cfg, mel_transform=mel_transform)
                    t1 = time.perf_counter()
                    pr = _predict_proba(model, lm.unsqueeze(0))[0]
                    t2 = time.perf_counter()
                    pick_peaks_multihead(pr, pp_cfg, mel_config=cfg)
                    t3 = time.perf_counter()

                    mel_ms = (t1 - t0) * 1000.0
                    inf_ms = (t2 - t1) * 1000.0
                    pp_ms = (t3 - t2) * 1000.0
                    e2e_ms = (t3 - t0) * 1000.0

                    mel_times.append(mel_ms)
                    inf_times.append(inf_ms)
                    pp_times.append(pp_ms)
                    e2e_times.append(e2e_ms)

                e2e_stats = _summarize_ms(e2e_times)
                rtf = (audio_duration_sec * 1000.0) / max(e2e_stats.mean_ms, 1e-6)

                results.append(
                    ThreadBenchmarkResult(
                        num_threads=n_threads,
                        warmup_runs=warmup_runs,
                        measured_runs=measured_runs,
                        log_mel=_summarize_ms(mel_times),
                        inference=_summarize_ms(inf_times),
                        postprocess=_summarize_ms(pp_times),
                        end_to_end=e2e_stats,
                        realtime_factor=round(rtf, 2),
                    )
                )
    finally:
        torch.set_num_threads(prev_threads)
        if was_training:
            model.train()

    return CPUBenchmarkReport(
        audio_duration_sec=float(audio_duration_sec),
        sample_rate=cfg.sample_rate,
        hop_length=cfg.hop_length,
        num_samples=num_samples,
        num_frames=num_frames,
        model_format=model_format,
        model_path=model_path,
        torch_version=str(torch.__version__),
        cpu_count=int(os.cpu_count() or 1),
        platform=platform.platform(),
        results_by_threads=results,
    )


def _build_cli() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Executa benchmark real de latência CPU (áudio de 3 min, 1/2/4 threads)."
    )
    source = parser.add_mutually_exclusive_group()
    source.add_argument(
        "--model-pt",
        type=Path,
        default=None,
        help="Caminho para modelo TorchScript (.pt) exportado.",
    )
    source.add_argument(
        "--checkpoint",
        type=Path,
        default=None,
        help="Caminho para checkpoint de treino (load_checkpoint).",
    )
    parser.add_argument(
        "--duration-sec",
        type=float,
        default=DEFAULT_BENCHMARK_DURATION_SEC,
        help="Duração do áudio de referência em segundos (padrão: 180.0).",
    )
    parser.add_argument(
        "--threads",
        type=int,
        nargs="+",
        default=list(DEFAULT_BENCHMARK_THREADS),
        help="Lista de quantidades de threads CPU a testar (padrão: 1 2 4).",
    )
    parser.add_argument("--warmup", type=int, default=2)
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Caminho opcional para salvar o relatório JSON.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = _build_cli().parse_args(argv)
    if args.model_pt is not None:
        model: torch.nn.Module | torch.jit.ScriptModule = torch.jit.load(
            str(args.model_pt), map_location="cpu"
        )
        model_format = "torchscript"
        model_path_str: str | None = str(args.model_pt)
    elif args.checkpoint is not None:
        model, _ = load_checkpoint(args.checkpoint)
        model_format = "eager_checkpoint"
        model_path_str = str(args.checkpoint)
    else:
        model = ResonantiaTCN()
        model_format = "eager_untrained"
        model_path_str = None

    report = benchmark_cpu_latency(
        model,
        audio_duration_sec=args.duration_sec,
        threads_list=args.threads,
        warmup_runs=args.warmup,
        measured_runs=args.runs,
        seed=args.seed,
        model_format=model_format,
        model_path=model_path_str,
    )
    rendered = json.dumps(report.to_dict(), indent=2, ensure_ascii=False)
    if args.output is not None:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding="utf-8")
    print(rendered)
    return 0


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
