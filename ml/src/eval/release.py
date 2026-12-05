"""Pipeline de release do modelo ResonantiaTCN: calibração, export TorchScript e avaliação.

Executa de forma 100% determinística e auditável:
  1. Carregamento seguro do melhor checkpoint (`weights_only=True`);
  2. Calibração de thresholds (`beat`, `downbeat`, `onset`) exclusivamente no split `val`;
  3. Export `torch.jit.script` para `worker/models/resonantia_tcn_v1.pt` + validação de
     paridade numérica eager vs TorchScript (`max_abs_diff < 1e-5`) em múltiplos `T`;
  4. Avaliação oficial do modelo TorchScript nos splits `val` e `test` (separado por dataset);
  5. Benchmark real de latência CPU (áudio de 3 min em 1, 2 e 4 threads);
  6. Gravação do sidecar `worker/models/resonantia_tcn_v1.meta.json`.
"""

from __future__ import annotations

import argparse
from collections.abc import Sequence
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
import hashlib
import json
import logging
from pathlib import Path
from typing import Any

import torch
import torchaudio

from resonantia_ml.data.audio_features import LogMelConfig
from resonantia_ml.eval.benchmark import (
    DEFAULT_BENCHMARK_DURATION_SEC,
    DEFAULT_BENCHMARK_THREADS,
    benchmark_cpu_latency,
)
from resonantia_ml.eval.metrics import (
    DEFAULT_TOLERANCE_MS,
    DEFAULT_TRIM_START_MS,
    CalibrationObjective,
    calibrate_thresholds_on_predictions,
    collect_split_predictions,
    evaluate_predictions,
)
from resonantia_ml.eval.postprocess import PostProcessConfig
from resonantia_ml.models.tcn import HEAD_NAMES, ResonantiaTCN, export_torchscript
from resonantia_ml.runtime import configure_ml_runtime
from resonantia_ml.training.train import load_checkpoint

logger = logging.getLogger(__name__)

META_SCHEMA_VERSION: str = "1.0"
DEFAULT_PARITY_LENGTHS: tuple[int, ...] = (64, 257, 1024, 15_504)
DEFAULT_PARITY_TOLERANCE: float = 1e-5


@dataclass(frozen=True, slots=True)
class ParityCheckReport:
    """Resultado numérico da verificação de paridade eager vs TorchScript."""

    test_lengths: list[int]
    tolerance: float
    max_abs_diff_logits: float
    max_abs_diff_proba: float
    passed: bool

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True, slots=True)
class ReleaseConfig:
    """Configuração imutável do pipeline de exportação e avaliação de release."""

    checkpoint_path: Path
    manifest_path: Path = Path("ml/datasets/processed/manifest.json")
    output_pt_path: Path = Path("worker/models/resonantia_tcn_v1.pt")
    output_meta_path: Path = Path("worker/models/resonantia_tcn_v1.meta.json")
    model_version: str = "resonantia_tcn_v1"
    tolerance_ms: float = DEFAULT_TOLERANCE_MS
    trim_start_ms: float = DEFAULT_TRIM_START_MS
    calibration_objective: CalibrationObjective = "dataset_macro_f1"
    parity_test_lengths: tuple[int, ...] = DEFAULT_PARITY_LENGTHS
    parity_tolerance: float = DEFAULT_PARITY_TOLERANCE
    benchmark_duration_sec: float = DEFAULT_BENCHMARK_DURATION_SEC
    benchmark_threads: tuple[int, ...] = DEFAULT_BENCHMARK_THREADS
    benchmark_warmup_runs: int = 2
    benchmark_measured_runs: int = 5
    datasets: tuple[str, ...] | None = None
    seed: int = 42
    num_threads: int | None = None
    base_postprocess: PostProcessConfig = field(default_factory=PostProcessConfig)

    def __post_init__(self) -> None:
        if not self.model_version.strip():
            raise ValueError("model_version não pode ser vazio.")
        if self.parity_tolerance <= 0.0:
            raise ValueError(f"parity_tolerance deve ser > 0; recebido: {self.parity_tolerance}")
        if not self.parity_test_lengths or any(t < 1 for t in self.parity_test_lengths):
            raise ValueError(
                f"parity_test_lengths deve conter inteiros >= 1; recebido: {self.parity_test_lengths}"
            )


def _compute_file_sha256(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def verify_torchscript_parity(
    eager_model: ResonantiaTCN,
    scripted_model: torch.jit.ScriptModule,
    *,
    test_lengths: Sequence[int] = DEFAULT_PARITY_LENGTHS,
    tolerance: float = DEFAULT_PARITY_TOLERANCE,
    seed: int = 2026,
) -> ParityCheckReport:
    """Valida paridade numérica eager vs TorchScript em múltiplos comprimentos T."""
    if not test_lengths or any(int(t) < 1 for t in test_lengths):
        raise ValueError(f"test_lengths deve conter inteiros >= 1; recebido: {test_lengths}")
    if tolerance <= 0.0:
        raise ValueError(f"tolerance deve ser > 0; recebido: {tolerance}")

    eager_model.eval()
    scripted_model.eval()
    gen = torch.Generator(device="cpu").manual_seed(seed)

    max_diff_logits = 0.0
    max_diff_proba = 0.0
    lengths_int = [int(t) for t in test_lengths]

    with torch.inference_mode():
        for t_len in lengths_int:
            sample = torch.randn(
                (1, 1, eager_model.n_mels, t_len),
                generator=gen,
                dtype=torch.float32,
            )
            eager_logits = eager_model(sample)
            script_logits = scripted_model(sample)
            diff_logits = float((eager_logits - script_logits).abs().max().item())
            max_diff_logits = max(max_diff_logits, diff_logits)

            eager_proba = eager_model.predict_proba(sample)
            script_proba = scripted_model.predict_proba(sample)
            diff_proba = float((eager_proba - script_proba).abs().max().item())
            max_diff_proba = max(max_diff_proba, diff_proba)

    passed = max_diff_logits < tolerance and max_diff_proba < tolerance
    report = ParityCheckReport(
        test_lengths=lengths_int,
        tolerance=float(tolerance),
        max_abs_diff_logits=float(f"{max_diff_logits:.3e}"),
        max_abs_diff_proba=float(f"{max_diff_proba:.3e}"),
        passed=passed,
    )
    if not passed:
        raise RuntimeError(
            "Falha na paridade numérica eager vs TorchScript: "
            f"max_abs_diff_logits={max_diff_logits:.2e}, "
            f"max_abs_diff_proba={max_diff_proba:.2e} (tol={tolerance:.2e})"
        )
    return report


def export_and_evaluate_release(config: ReleaseConfig) -> dict[str, Any]:
    """Executa calibração (val), export TorchScript, avaliação (test) e benchmark CPU."""
    runtime_info = configure_ml_runtime(seed=config.seed, num_threads=config.num_threads)
    logger.info(
        "Iniciando release '%s' a partir de '%s' (torch=%s, threads=%d)",
        config.model_version,
        config.checkpoint_path,
        runtime_info.torch_version,
        runtime_info.num_threads,
    )

    manifest_file = Path(config.manifest_path)
    if not manifest_file.is_file():
        raise FileNotFoundError(f"manifest.json não encontrado: {manifest_file}")
    manifest_payload = json.loads(manifest_file.read_text(encoding="utf-8"))

    eager_model, ckpt_payload = load_checkpoint(config.checkpoint_path)

    raw_mel_cfg = ckpt_payload.get("log_mel_config") or manifest_payload.get("log_mel_config")
    mel_cfg = LogMelConfig.from_dict(raw_mel_cfg) if isinstance(raw_mel_cfg, dict) else LogMelConfig()

    # 1. Calibração de thresholds exclusivamente no split val (modelo eager)
    logger.info("Coletando predições do split 'val' para calibração de thresholds...")
    val_preds_eager = collect_split_predictions(
        eager_model,
        manifest_file,
        split="val",
        datasets=config.datasets,
    )
    calibrated_pp_cfg, calibration_result = calibrate_thresholds_on_predictions(
        val_preds_eager,
        config.base_postprocess,
        tolerance_ms=config.tolerance_ms,
        trim_start_ms=config.trim_start_ms,
        objective=config.calibration_objective,
        mel_config=mel_cfg,
    )
    logger.info("Thresholds calibrados no split 'val': %s", calibration_result.thresholds)

    # 2. Export TorchScript (.pt) + recarga do disco + verificação de paridade numérica
    out_pt = Path(config.output_pt_path)
    out_pt.parent.mkdir(parents=True, exist_ok=True)
    export_torchscript(eager_model, out_pt, verify_parity=False)

    scripted_model: torch.jit.ScriptModule = torch.jit.load(str(out_pt), map_location="cpu")
    scripted_model.eval()

    parity_report = verify_torchscript_parity(
        eager_model,
        scripted_model,
        test_lengths=config.parity_test_lengths,
        tolerance=config.parity_tolerance,
    )
    model_sha256 = _compute_file_sha256(out_pt)
    model_size_bytes = int(out_pt.stat().st_size)
    logger.info(
        "TorchScript exportado em '%s' (%.2f MB, sha256=%s..., max_diff_proba=%.2e)",
        out_pt,
        model_size_bytes / (1024.0 * 1024.0),
        model_sha256[:12],
        parity_report.max_abs_diff_proba,
    )

    # 3. Avaliação oficial usando o modelo TorchScript recarregado nos splits val e test
    logger.info("Avaliando modelo TorchScript exportado nos splits 'val' e 'test'...")
    val_preds_ts = collect_split_predictions(
        scripted_model,
        manifest_file,
        split="val",
        datasets=config.datasets,
    )
    test_preds_ts = collect_split_predictions(
        scripted_model,
        manifest_file,
        split="test",
        datasets=config.datasets,
    )
    val_report = evaluate_predictions(
        val_preds_ts,
        calibrated_pp_cfg,
        split="val",
        tolerance_ms=config.tolerance_ms,
        trim_start_ms=config.trim_start_ms,
        mel_config=mel_cfg,
    )
    test_report = evaluate_predictions(
        test_preds_ts,
        calibrated_pp_cfg,
        split="test",
        tolerance_ms=config.tolerance_ms,
        trim_start_ms=config.trim_start_ms,
        mel_config=mel_cfg,
    )

    # 4. Benchmark real de latência CPU no modelo TorchScript exportado
    logger.info(
        "Executando benchmark CPU (%.1fs, threads=%s)...",
        config.benchmark_duration_sec,
        list(config.benchmark_threads),
    )
    benchmark_report = benchmark_cpu_latency(
        scripted_model,
        audio_duration_sec=config.benchmark_duration_sec,
        threads_list=config.benchmark_threads,
        warmup_runs=config.benchmark_warmup_runs,
        measured_runs=config.benchmark_measured_runs,
        mel_config=mel_cfg,
        postprocess_config=calibrated_pp_cfg,
        seed=config.seed,
        model_format="torchscript",
        model_path=out_pt.name,
    )

    # 5. Montagem e gravação do sidecar meta.json
    meta_payload: dict[str, Any] = {
        "schema_version": META_SCHEMA_VERSION,
        "generated_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "model_version": config.model_version,
        "model_format": "torchscript",
        "model_file": out_pt.name,
        "model_sha256": model_sha256,
        "model_size_bytes": model_size_bytes,
        "model_size_mb": round(model_size_bytes / (1024.0 * 1024.0), 4),
        "runtime": {
            "torch_version": str(torch.__version__),
            "torchaudio_version": str(torchaudio.__version__),
            "device": "cpu",
        },
        "head_names": list(HEAD_NAMES),
        "architecture": eager_model.summary_dict(
            hop_length=mel_cfg.hop_length,
            sample_rate=mel_cfg.sample_rate,
        ),
        "log_mel_config": mel_cfg.to_dict(),
        "parity_check": parity_report.to_dict(),
        "postprocess_config": calibrated_pp_cfg.to_dict(),
        "calibration": calibration_result.to_dict(),
        "training_summary": {
            "checkpoint_epoch": int(ckpt_payload.get("epoch", 0)),
            "best_val_loss": float(ckpt_payload.get("best_val_loss", 0.0)),
            "train_config": ckpt_payload.get("train_config"),
            "checkpoint_metrics": ckpt_payload.get("metrics"),
            "dataset_summary": manifest_payload.get("summary"),
        },
        "validation_metrics": val_report.to_dict(),
        "test_metrics": test_report.to_dict(),
        "cpu_latency_benchmark": benchmark_report.to_dict(),
    }

    out_meta = Path(config.output_meta_path)
    out_meta.parent.mkdir(parents=True, exist_ok=True)
    out_meta.write_text(
        json.dumps(meta_payload, indent=2, ensure_ascii=False),
        encoding="utf-8",
    )
    logger.info("Metadados de release gravados em '%s'", out_meta)
    return meta_payload


def _build_cli() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Calibra thresholds no val, exporta TorchScript (.pt + meta.json), avalia no test e mede latência CPU."
    )
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument(
        "--manifest",
        type=Path,
        default=Path("ml/datasets/processed/manifest.json"),
    )
    parser.add_argument(
        "--output-pt",
        type=Path,
        default=Path("worker/models/resonantia_tcn_v1.pt"),
    )
    parser.add_argument(
        "--output-meta",
        type=Path,
        default=Path("worker/models/resonantia_tcn_v1.meta.json"),
    )
    parser.add_argument("--model-version", type=str, default="resonantia_tcn_v1")
    parser.add_argument("--tolerance-ms", type=float, default=DEFAULT_TOLERANCE_MS)
    parser.add_argument("--trim-start-ms", type=float, default=DEFAULT_TRIM_START_MS)
    parser.add_argument(
        "--calibration-objective",
        choices=("dataset_macro_f1", "track_macro_f1"),
        default="dataset_macro_f1",
    )
    parser.add_argument(
        "--benchmark-duration-sec",
        type=float,
        default=DEFAULT_BENCHMARK_DURATION_SEC,
    )
    parser.add_argument(
        "--benchmark-threads",
        type=int,
        nargs="+",
        default=list(DEFAULT_BENCHMARK_THREADS),
    )
    parser.add_argument("--benchmark-warmup", type=int, default=2)
    parser.add_argument("--benchmark-runs", type=int, default=5)
    parser.add_argument("--datasets", nargs="+", default=None)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--num-threads", type=int, default=None)
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s | %(levelname)s | %(name)s | %(message)s",
    )
    args = _build_cli().parse_args(argv)
    cfg = ReleaseConfig(
        checkpoint_path=args.checkpoint,
        manifest_path=args.manifest,
        output_pt_path=args.output_pt,
        output_meta_path=args.output_meta,
        model_version=args.model_version,
        tolerance_ms=args.tolerance_ms,
        trim_start_ms=args.trim_start_ms,
        calibration_objective=args.calibration_objective,
        benchmark_duration_sec=args.benchmark_duration_sec,
        benchmark_threads=tuple(args.benchmark_threads),
        benchmark_warmup_runs=args.benchmark_warmup,
        benchmark_measured_runs=args.benchmark_runs,
        datasets=tuple(args.datasets) if args.datasets else None,
        seed=args.seed,
        num_threads=args.num_threads,
    )
    payload = export_and_evaluate_release(cfg)
    summary = {
        "model_file": payload["model_file"],
        "model_size_mb": payload["model_size_mb"],
        "model_sha256": payload["model_sha256"],
        "parity_check": payload["parity_check"],
        "calibrated_thresholds": payload["calibration"]["thresholds"],
        "test_dataset_macro_f1": payload["test_metrics"]["dataset_macro_f1_by_head"],
        "test_by_dataset": {
            ds: {
                head: {
                    "macro_f1": m["macro_f1"],
                    "macro_precision": m["macro_precision"],
                    "macro_recall": m["macro_recall"],
                    "mean_abs_error_ms": m["mean_abs_error_ms"],
                }
                for head, m in heads.items()
            }
            for ds, heads in payload["test_metrics"]["by_dataset"].items()
        },
        "cpu_latency_3min_ms": {
            str(r["num_threads"]): {
                "inference_mean_ms": r["inference"]["mean_ms"],
                "end_to_end_mean_ms": r["end_to_end"]["mean_ms"],
                "realtime_factor": r["realtime_factor"],
            }
            for r in payload["cpu_latency_benchmark"]["results_by_threads"]
        },
    }
    print(json.dumps(summary, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
