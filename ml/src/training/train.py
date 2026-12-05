"""Pipeline de treinamento determinístico em CPU para ResonantiaTCN."""

from __future__ import annotations

import argparse
from collections import defaultdict
from collections.abc import Sequence
from dataclasses import asdict, dataclass, field
import json
import logging
import math
from pathlib import Path
import time
from typing import Any

import torch
import torch.nn as nn
from torch.optim import AdamW
from torch.optim.lr_scheduler import CosineAnnealingLR

from resonantia_ml.models.tcn import HEAD_NAMES, ResonantiaTCN, TCNConfig
from resonantia_ml.runtime import configure_ml_runtime
from resonantia_ml.training.dataset import (
    AugmentationConfig,
    ResonantiaManifestDataset,
    build_dataloader,
)
from resonantia_ml.training.losses import LossConfig, MaskedMultiHeadBCELoss

logger = logging.getLogger(__name__)


@dataclass(frozen=True, slots=True)
class TrainConfig:
    """Configuração completa e serializável do treinamento da ResonantiaTCN."""

    manifest_path: Path = Path("ml/datasets/processed/manifest.json")
    checkpoint_dir: Path = Path("ml/checkpoints")
    run_name: str = "tcn_v1"
    seed: int = 42
    num_threads: int | None = None
    num_workers: int = 0
    epochs: int = 40
    batch_size: int = 16
    val_batch_size: int = 8
    crop_frames: int = 1024
    learning_rate: float = 1e-3
    min_lr: float = 1e-5
    weight_decay: float = 1e-4
    grad_clip_norm: float = 1.0
    early_stopping_patience: int = 8
    early_stopping_min_delta: float = 1e-4
    cache_in_memory: bool = True
    datasets: tuple[str, ...] | None = None
    model: TCNConfig = field(default_factory=TCNConfig)
    loss: LossConfig = field(default_factory=LossConfig)
    augmentation: AugmentationConfig = field(default_factory=AugmentationConfig)

    def __post_init__(self) -> None:
        if not self.run_name.strip():
            raise ValueError("run_name não pode ser vazio.")
        if self.seed < 0:
            raise ValueError(f"seed deve ser >= 0; recebido: {self.seed}")
        if self.num_workers < 0:
            raise ValueError(f"num_workers deve ser >= 0; recebido: {self.num_workers}")
        if self.epochs < 1:
            raise ValueError(f"epochs deve ser >= 1; recebido: {self.epochs}")
        if self.batch_size < 1 or self.val_batch_size < 1:
            raise ValueError("batch_size e val_batch_size devem ser >= 1.")
        if self.crop_frames < 1:
            raise ValueError(f"crop_frames deve ser >= 1; recebido: {self.crop_frames}")
        if not math.isfinite(self.learning_rate) or self.learning_rate <= 0.0:
            raise ValueError(f"learning_rate deve ser > 0; recebido: {self.learning_rate}")
        if not math.isfinite(self.min_lr) or self.min_lr < 0.0 or self.min_lr > self.learning_rate:
            raise ValueError(f"min_lr deve estar em [0, learning_rate]; recebido: {self.min_lr}")
        if not math.isfinite(self.weight_decay) or self.weight_decay < 0.0:
            raise ValueError(f"weight_decay deve ser >= 0; recebido: {self.weight_decay}")
        if not math.isfinite(self.grad_clip_norm) or self.grad_clip_norm <= 0.0:
            raise ValueError(f"grad_clip_norm deve ser > 0; recebido: {self.grad_clip_norm}")
        if self.early_stopping_patience < 1:
            raise ValueError(
                f"early_stopping_patience deve ser >= 1; recebido: {self.early_stopping_patience}"
            )
        if not math.isfinite(self.early_stopping_min_delta) or self.early_stopping_min_delta < 0.0:
            raise ValueError(
                f"early_stopping_min_delta deve ser >= 0; recebido: {self.early_stopping_min_delta}"
            )

    def to_dict(self) -> dict[str, Any]:
        """Serializa TrainConfig apenas com tipos primitivos JSON/weights_only."""
        payload = asdict(self)
        payload["manifest_path"] = str(self.manifest_path)
        payload["checkpoint_dir"] = str(self.checkpoint_dir)
        payload["datasets"] = list(self.datasets) if self.datasets is not None else None
        payload["model"] = self.model.to_dict()
        payload["loss"] = self.loss.to_dict()
        payload["augmentation"] = self.augmentation.to_dict()
        return payload


@dataclass(frozen=True, slots=True)
class EpochMetrics:
    """Resumo de métricas de uma época de treinamento e validação."""

    epoch: int
    lr: float
    train_loss: float
    train_head_losses: dict[str, float | None]
    val_loss: float
    val_head_losses: dict[str, float | None]
    val_dataset_losses: dict[str, float]
    duration_sec: float

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True, slots=True)
class TrainResult:
    """Resultado completo do ciclo de treino com caminhos dos artefatos salvos."""

    run_name: str
    best_epoch: int
    best_val_loss: float
    stopped_early: bool
    epochs_ran: int
    best_checkpoint_path: Path
    last_checkpoint_path: Path
    history_path: Path
    history: list[EpochMetrics]

    def to_dict(self) -> dict[str, Any]:
        return {
            "run_name": self.run_name,
            "best_epoch": self.best_epoch,
            "best_val_loss": self.best_val_loss,
            "stopped_early": self.stopped_early,
            "epochs_ran": self.epochs_ran,
            "best_checkpoint_path": str(self.best_checkpoint_path),
            "last_checkpoint_path": str(self.last_checkpoint_path),
            "history_path": str(self.history_path),
            "history": [m.to_dict() for m in self.history],
        }


def _aggregate_epoch_heads(
    sums: dict[str, float],
    counts: dict[str, int],
) -> dict[str, float | None]:
    return {
        name: (round(sums[name] / counts[name], 6) if counts[name] > 0 else None)
        for name in HEAD_NAMES
    }


def _evaluate_split(
    model: ResonantiaTCN,
    criterion: MaskedMultiHeadBCELoss,
    dataloader: torch.utils.data.DataLoader[dict[str, Any]],
) -> tuple[float, dict[str, float | None], dict[str, float]]:
    model.eval()
    total_loss_sum = 0.0
    total_samples = 0
    head_sums: dict[str, float] = {name: 0.0 for name in HEAD_NAMES}
    head_counts: dict[str, int] = {name: 0 for name in HEAD_NAMES}
    ds_sums: dict[str, float] = defaultdict(float)
    ds_counts: dict[str, int] = defaultdict(int)

    with torch.inference_mode():
        for batch in dataloader:
            log_mel = batch["log_mel"]
            targets = batch["targets"]
            head_mask = batch["head_mask"]
            valid_mask = batch["valid_mask"]
            datasets = batch["dataset"]

            logits = model(log_mel)
            breakdown = criterion.forward_with_breakdown(
                logits, targets, head_mask, valid_mask=valid_mask
            )
            batch_n = int(log_mel.size(0))
            batch_loss = float(breakdown.total.item())
            total_loss_sum += batch_loss * batch_n
            total_samples += batch_n

            for name in HEAD_NAMES:
                val = getattr(breakdown, name)
                if val is not None:
                    head_sums[name] += float(val) * batch_n
                    head_counts[name] += batch_n

            # Métrica individual por dataset quando o batch contém múltiplos datasets
            if len(set(datasets)) == 1:
                ds_name = str(datasets[0])
                ds_sums[ds_name] += batch_loss * batch_n
                ds_counts[ds_name] += batch_n
            else:
                for idx, ds_name in enumerate(datasets):
                    item_bd = criterion.forward_with_breakdown(
                        logits[idx : idx + 1],
                        targets[idx : idx + 1],
                        head_mask[idx : idx + 1],
                        valid_mask=valid_mask[idx : idx + 1],
                    )
                    ds_sums[str(ds_name)] += float(item_bd.total.item())
                    ds_counts[str(ds_name)] += 1

    mean_loss = total_loss_sum / max(1, total_samples)
    head_losses = _aggregate_epoch_heads(head_sums, head_counts)
    dataset_losses = {
        ds: round(ds_sums[ds] / ds_counts[ds], 6)
        for ds in sorted(ds_counts.keys())
        if ds_counts[ds] > 0
    }
    return mean_loss, head_losses, dataset_losses


def save_checkpoint(
    path: str | Path,
    *,
    model: ResonantiaTCN,
    optimizer: AdamW,
    scheduler: CosineAnnealingLR,
    epoch: int,
    best_val_loss: float,
    train_config: TrainConfig,
    metrics: EpochMetrics,
    log_mel_config: dict[str, Any] | None = None,
) -> Path:
    """Salva checkpoint 100% compatível com torch.load(..., weights_only=True)."""
    dest = Path(path)
    dest.parent.mkdir(parents=True, exist_ok=True)
    payload: dict[str, Any] = {
        "schema_version": "1.0",
        "epoch": int(epoch),
        "best_val_loss": float(best_val_loss),
        "model_config": model.config.to_dict(),
        "log_mel_config": log_mel_config,
        "model_state_dict": model.state_dict(),
        "optimizer_state_dict": optimizer.state_dict(),
        "scheduler_state_dict": scheduler.state_dict(),
        "train_config": train_config.to_dict(),
        "metrics": metrics.to_dict(),
    }
    torch.save(payload, dest)
    return dest


def load_checkpoint(checkpoint_path: str | Path) -> tuple[ResonantiaTCN, dict[str, Any]]:
    """Carrega checkpoint seguro (`weights_only=True`) e reconstrói ResonantiaTCN."""
    ckpt_path = Path(checkpoint_path)
    if not ckpt_path.is_file():
        raise FileNotFoundError(f"Checkpoint não encontrado: {ckpt_path}")

    payload = torch.load(ckpt_path, map_location="cpu", weights_only=True)
    model_cfg = TCNConfig.from_dict(payload["model_config"])
    model = ResonantiaTCN(model_cfg)
    model.load_state_dict(payload["model_state_dict"])
    model.eval()
    return model, payload


def train_model(config: TrainConfig) -> TrainResult:
    """Executa treinamento determinístico em CPU com early stopping e checkpoints."""
    runtime_info = configure_ml_runtime(seed=config.seed, num_threads=config.num_threads)
    logger.info(
        "Iniciando treino '%s' (torch=%s, threads=%d, seed=%d)",
        config.run_name,
        runtime_info.torch_version,
        runtime_info.num_threads,
        runtime_info.seed,
    )

    manifest_payload = json.loads(Path(config.manifest_path).read_text(encoding="utf-8"))
    log_mel_config: dict[str, Any] | None = manifest_payload.get("log_mel_config")

    train_dataset = ResonantiaManifestDataset(
        config.manifest_path,
        split="train",
        datasets=config.datasets,
        crop_frames=config.crop_frames,
        random_crop=True,
        augmentation=config.augmentation,
        cache_in_memory=config.cache_in_memory,
        seed=config.seed,
    )
    val_dataset = ResonantiaManifestDataset(
        config.manifest_path,
        split="val",
        datasets=config.datasets,
        crop_frames=None,
        random_crop=False,
        augmentation=None,
        cache_in_memory=config.cache_in_memory,
        seed=config.seed,
    )

    train_loader = build_dataloader(
        train_dataset,
        batch_size=config.batch_size,
        shuffle=True,
        seed=config.seed,
        num_workers=config.num_workers,
    )
    val_loader = build_dataloader(
        val_dataset,
        batch_size=config.val_batch_size,
        shuffle=False,
        seed=config.seed,
        num_workers=config.num_workers,
    )

    model = ResonantiaTCN(config.model)
    criterion = MaskedMultiHeadBCELoss(config.loss)
    optimizer = AdamW(
        model.parameters(),
        lr=config.learning_rate,
        weight_decay=config.weight_decay,
    )
    scheduler = CosineAnnealingLR(
        optimizer,
        T_max=config.epochs,
        eta_min=config.min_lr,
    )

    ckpt_dir = Path(config.checkpoint_dir)
    ckpt_dir.mkdir(parents=True, exist_ok=True)
    best_path = ckpt_dir / f"{config.run_name}_best.pt"
    last_path = ckpt_dir / f"{config.run_name}_last.pt"
    history_path = ckpt_dir / f"{config.run_name}_history.json"

    best_val_loss = float("inf")
    best_epoch = 0
    epochs_without_improvement = 0
    stopped_early = False
    history: list[EpochMetrics] = []

    for epoch in range(1, config.epochs + 1):
        t0 = time.perf_counter()
        model.train()
        train_loss_sum = 0.0
        train_samples = 0
        train_head_sums: dict[str, float] = {name: 0.0 for name in HEAD_NAMES}
        train_head_counts: dict[str, int] = {name: 0 for name in HEAD_NAMES}

        for batch in train_loader:
            optimizer.zero_grad(set_to_none=True)
            logits = model(batch["log_mel"])
            breakdown = criterion.forward_with_breakdown(
                logits,
                batch["targets"],
                batch["head_mask"],
                valid_mask=batch["valid_mask"],
            )
            if not torch.isfinite(breakdown.total):
                raise RuntimeError(f"Loss não-finita detectada na época {epoch}.")

            breakdown.total.backward()
            nn.utils.clip_grad_norm_(model.parameters(), max_norm=config.grad_clip_norm)
            optimizer.step()

            batch_n = int(batch["log_mel"].size(0))
            train_loss_sum += float(breakdown.total.detach().item()) * batch_n
            train_samples += batch_n
            for name in HEAD_NAMES:
                val = getattr(breakdown, name)
                if val is not None:
                    train_head_sums[name] += float(val) * batch_n
                    train_head_counts[name] += batch_n

        current_lr = float(optimizer.param_groups[0]["lr"])
        scheduler.step()

        train_loss = train_loss_sum / max(1, train_samples)
        train_head_losses = _aggregate_epoch_heads(train_head_sums, train_head_counts)
        val_loss, val_head_losses, val_dataset_losses = _evaluate_split(
            model, criterion, val_loader
        )
        if not math.isfinite(val_loss):
            raise RuntimeError(f"val_loss não-finita detectada na época {epoch}.")
        duration_sec = round(time.perf_counter() - t0, 4)

        epoch_metrics = EpochMetrics(
            epoch=epoch,
            lr=round(current_lr, 8),
            train_loss=round(train_loss, 6),
            train_head_losses=train_head_losses,
            val_loss=round(val_loss, 6),
            val_head_losses=val_head_losses,
            val_dataset_losses=val_dataset_losses,
            duration_sec=duration_sec,
        )
        history.append(epoch_metrics)

        improved = val_loss < (best_val_loss - config.early_stopping_min_delta)
        if improved or epoch == 1:
            best_val_loss = val_loss
            best_epoch = epoch
            epochs_without_improvement = 0
            save_checkpoint(
                best_path,
                model=model,
                optimizer=optimizer,
                scheduler=scheduler,
                epoch=epoch,
                best_val_loss=best_val_loss,
                train_config=config,
                metrics=epoch_metrics,
                log_mel_config=log_mel_config,
            )
        else:
            epochs_without_improvement += 1

        save_checkpoint(
            last_path,
            model=model,
            optimizer=optimizer,
            scheduler=scheduler,
            epoch=epoch,
            best_val_loss=best_val_loss,
            train_config=config,
            metrics=epoch_metrics,
            log_mel_config=log_mel_config,
        )

        logger.info(
            "Época %03d/%03d | lr=%.2e | train_loss=%.4f | val_loss=%.4f | best=%.4f (@%03d) | %.2fs",
            epoch,
            config.epochs,
            current_lr,
            train_loss,
            val_loss,
            best_val_loss,
            best_epoch,
            duration_sec,
        )

        if epochs_without_improvement >= config.early_stopping_patience:
            stopped_early = True
            logger.info(
                "Early stopping acionado na época %d (patience=%d).",
                epoch,
                config.early_stopping_patience,
            )
            break

    result = TrainResult(
        run_name=config.run_name,
        best_epoch=best_epoch,
        best_val_loss=round(best_val_loss, 6),
        stopped_early=stopped_early,
        epochs_ran=len(history),
        best_checkpoint_path=best_path,
        last_checkpoint_path=last_path,
        history_path=history_path,
        history=history,
    )
    history_path.write_text(
        json.dumps(result.to_dict(), indent=2, ensure_ascii=False),
        encoding="utf-8",
    )
    return result


def _build_cli() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Treina ResonantiaTCN em CPU com MaskedMultiHeadBCELoss e checkpoints seguros."
    )
    parser.add_argument(
        "--manifest",
        type=Path,
        default=Path("ml/datasets/processed/manifest.json"),
        help="Caminho para manifest.json pré-computado no Card #3.",
    )
    parser.add_argument(
        "--checkpoint-dir",
        type=Path,
        default=Path("ml/checkpoints"),
        help="Diretório de saída para checkpoints e histórico JSON.",
    )
    parser.add_argument("--run-name", type=str, default="tcn_v1")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--num-threads", type=int, default=None)
    parser.add_argument("--epochs", type=int, default=40)
    parser.add_argument("--batch-size", type=int, default=16)
    parser.add_argument("--val-batch-size", type=int, default=8)
    parser.add_argument("--crop-frames", type=int, default=1024)
    parser.add_argument("--lr", type=float, default=1e-3)
    parser.add_argument("--min-lr", type=float, default=1e-5)
    parser.add_argument("--weight-decay", type=float, default=1e-4)
    parser.add_argument("--grad-clip", type=float, default=1.0)
    parser.add_argument("--patience", type=int, default=8)
    parser.add_argument("--min-delta", type=float, default=1e-4)
    parser.add_argument(
        "--datasets",
        nargs="+",
        default=None,
        help="Subconjunto opcional de datasets (ex.: ballroom gtzan synthetic).",
    )
    parser.add_argument(
        "--no-cache",
        action="store_true",
        help="Desabilita cache dos tensores .pt em memória RAM.",
    )
    parser.add_argument(
        "--no-augment",
        action="store_true",
        help="Desabilita SpecAugment e ganho no split de treino.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s | %(levelname)s | %(name)s | %(message)s",
    )
    args = _build_cli().parse_args(argv)
    config = TrainConfig(
        manifest_path=args.manifest,
        checkpoint_dir=args.checkpoint_dir,
        run_name=args.run_name,
        seed=args.seed,
        num_threads=args.num_threads,
        epochs=args.epochs,
        batch_size=args.batch_size,
        val_batch_size=args.val_batch_size,
        crop_frames=args.crop_frames,
        learning_rate=args.lr,
        min_lr=args.min_lr,
        weight_decay=args.weight_decay,
        grad_clip_norm=args.grad_clip,
        early_stopping_patience=args.patience,
        early_stopping_min_delta=args.min_delta,
        cache_in_memory=not args.no_cache,
        datasets=tuple(args.datasets) if args.datasets else None,
        augmentation=AugmentationConfig(enabled=not args.no_augment),
    )
    result = train_model(config)
    print(json.dumps(result.to_dict(), indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
