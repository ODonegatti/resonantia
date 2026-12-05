"""Carregador TorchScript autocontido da ResonantiaTCN no /worker.

Opera exclusivamente sobre `resonantia_tcn_v1.pt` + `resonantia_tcn_v1.meta.json`,
sem importar código de `/ml` e sem duplicar a classe da rede neural.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import hashlib
import json
from pathlib import Path
from typing import Any

import torch
import torchaudio

from resonantia_worker.model.runtime import (
    DEFAULT_HOP_LENGTH,
    DEFAULT_N_FFT,
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
    seed_from_sha256,
)

EXPECTED_HEAD_NAMES: tuple[str, str, str] = ("beat", "downbeat", "onset")
DEFAULT_TARGET_RMS: float = 0.1
DEFAULT_MAX_PEAK: float = 0.99


@dataclass(frozen=True, slots=True)
class TCNModelMetadata:
    """Metadados validados carregados do sidecar `<model>.meta.json`."""

    schema_version: str
    model_version: str
    model_file: str
    model_sha256: str
    model_size_bytes: int
    head_names: tuple[str, str, str]
    sample_rate: int
    n_fft: int
    hop_length: int
    n_mels: int
    normalize_audio: bool
    target_rms: float
    max_peak: float
    thresholds: dict[str, float]
    postprocess_config: dict[str, dict[str, Any]] = field(default_factory=dict)

    @classmethod
    def from_json_file(cls, path: str | Path) -> TCNModelMetadata:
        """Lê e valida o sidecar `.meta.json` gerado pelo pipeline de release."""
        meta_path = Path(path)
        if not meta_path.is_file():
            raise FileNotFoundError(f"Arquivo de metadados do modelo não encontrado: {meta_path}")

        payload: dict[str, Any] = json.loads(meta_path.read_text(encoding="utf-8"))
        head_names_raw = tuple(str(h) for h in payload.get("head_names", EXPECTED_HEAD_NAMES))
        if head_names_raw != EXPECTED_HEAD_NAMES:
            raise ValueError(
                f"head_names inválido em {meta_path}: esperado {EXPECTED_HEAD_NAMES}, obtido {head_names_raw}"
            )

        mel = payload.get("log_mel_config")
        if not isinstance(mel, dict):
            raise ValueError(f"log_mel_config ausente ou inválido em {meta_path}")

        pp = payload.get("postprocess_config", {})
        thresholds: dict[str, float] = {}
        postprocess_config: dict[str, dict[str, Any]] = {}
        for head in EXPECTED_HEAD_NAMES:
            head_cfg = pp.get(head, {}) if isinstance(pp, dict) else {}
            if not isinstance(head_cfg, dict):
                raise ValueError(f"postprocess_config.{head} inválido em {meta_path}")
            th = float(head_cfg.get("threshold", 0.5))
            if not (0.0 < th < 1.0):
                raise ValueError(f"Threshold inválido para '{head}' em {meta_path}: {th}")
            thresholds[head] = th
            postprocess_config[head] = dict(head_cfg)

        sha256 = str(payload.get("model_sha256", "")).strip().lower()
        if len(sha256) != 64:
            raise ValueError(f"model_sha256 inválido em {meta_path}: {sha256!r}")

        return cls(
            schema_version=str(payload.get("schema_version", "1.0")),
            model_version=str(payload.get("model_version", "unknown")),
            model_file=str(payload.get("model_file", "")),
            model_sha256=sha256,
            model_size_bytes=int(payload.get("model_size_bytes", 0)),
            head_names=EXPECTED_HEAD_NAMES,
            sample_rate=int(mel.get("sample_rate", DEFAULT_SAMPLE_RATE)),
            n_fft=int(mel.get("n_fft", DEFAULT_N_FFT)),
            hop_length=int(mel.get("hop_length", DEFAULT_HOP_LENGTH)),
            n_mels=int(mel.get("n_mels", DEFAULT_N_MELS)),
            normalize_audio=bool(mel.get("normalize_audio", True)),
            target_rms=float(mel.get("target_rms", DEFAULT_TARGET_RMS)),
            max_peak=float(mel.get("max_peak", DEFAULT_MAX_PEAK)),
            thresholds=thresholds,
            postprocess_config=postprocess_config,
        )


@dataclass(frozen=True, slots=True)
class TCNInferenceResult:
    """Saída validada de inferência multi-head `[3, T]` em CPU."""

    probabilities: torch.Tensor
    frames: int
    head_names: tuple[str, str, str]
    mean_probs: dict[str, float]
    max_probs: dict[str, float]


def compute_file_sha256(path: str | Path) -> str:
    """Calcula SHA-256 hexadecimal minúsculo em streaming."""
    file_path = Path(path)
    if not file_path.is_file():
        raise FileNotFoundError(f"Arquivo não encontrado: {file_path}")
    hasher = hashlib.sha256()
    with file_path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def _normalize_waveform_cpu(
    waveform: torch.Tensor,
    *,
    target_rms: float = DEFAULT_TARGET_RMS,
    max_peak: float = DEFAULT_MAX_PEAK,
    eps: float = 1e-8,
) -> torch.Tensor:
    rms = float(torch.sqrt(torch.mean(waveform * waveform)).item())
    if rms < eps:
        return torch.zeros_like(waveform)
    scaled = waveform * (target_rms / rms)
    peak = float(scaled.abs().max().item())
    if peak > max_peak and peak > eps:
        scaled = scaled * (max_peak / peak)
    return scaled


class LoadedTCNModel:
    """Wrapper seguro em torno do `torch.jit.ScriptModule` carregado em CPU."""

    def __init__(
        self,
        *,
        model_path: Path,
        script_module: torch.jit.ScriptModule,
        model_sha256: str,
        model_size_bytes: int,
        metadata: TCNModelMetadata | None = None,
        metadata_path: Path | None = None,
    ) -> None:
        self.model_path = model_path
        self.script_module = script_module
        self.model_sha256 = model_sha256
        self.model_size_bytes = model_size_bytes
        self.metadata = metadata
        self.metadata_path = metadata_path

        self.sample_rate = metadata.sample_rate if metadata is not None else DEFAULT_SAMPLE_RATE
        self.n_fft = metadata.n_fft if metadata is not None else DEFAULT_N_FFT
        self.hop_length = metadata.hop_length if metadata is not None else DEFAULT_HOP_LENGTH
        self.n_mels = metadata.n_mels if metadata is not None else DEFAULT_N_MELS
        self.normalize_audio = metadata.normalize_audio if metadata is not None else True
        self.target_rms = metadata.target_rms if metadata is not None else DEFAULT_TARGET_RMS
        self.max_peak = metadata.max_peak if metadata is not None else DEFAULT_MAX_PEAK

        self._mel_transform = torchaudio.transforms.MelSpectrogram(
            sample_rate=self.sample_rate,
            n_fft=self.n_fft,
            hop_length=self.hop_length,
            n_mels=self.n_mels,
        )

    @property
    def mel_transform(self) -> torchaudio.transforms.MelSpectrogram:
        """Retorna a instância reutilizável de `MelSpectrogram` alinhada ao modelo."""
        return self._mel_transform

    def predict_proba(self, log_mel: torch.Tensor) -> TCNInferenceResult:
        """Executa inferência CPU (`torch.inference_mode()`) em `[1, 80, T]` ou `[1, 1, 80, T]`."""
        tensor = log_mel.detach().to(device="cpu", dtype=torch.float32)
        if tensor.ndim == 3 and tensor.shape[0] == 1:
            batch = tensor.unsqueeze(0)
        elif tensor.ndim == 4 and tensor.shape[0] == 1 and tensor.shape[1] == 1:
            batch = tensor
        else:
            raise ValueError(
                f"log_mel deve ter shape [1, {self.n_mels}, T] ou [1, 1, {self.n_mels}, T]; "
                f"recebido: {tuple(tensor.shape)}"
            )

        if int(batch.shape[2]) != self.n_mels:
            raise ValueError(
                f"Esperado n_mels={self.n_mels}; recebido: {int(batch.shape[2])}"
            )
        if int(batch.shape[3]) < 1:
            raise ValueError("log_mel deve conter ao menos 1 frame temporal (T >= 1).")

        with torch.inference_mode():
            probs_batch = self.script_module.predict_proba(batch)
            probs = probs_batch[0].to(device="cpu", dtype=torch.float32).contiguous()

        if probs.ndim != 2 or int(probs.shape[0]) != 3 or int(probs.shape[1]) != int(batch.shape[3]):
            raise RuntimeError(
                f"Saída inesperada do modelo TorchScript: {tuple(probs.shape)} "
                f"(esperado (3, {int(batch.shape[3])}))"
            )
        if not torch.isfinite(probs).all():
            raise RuntimeError("Modelo TorchScript produziu valores não-finitos (NaN/Inf).")

        min_val = float(probs.min().item())
        max_val = float(probs.max().item())
        if min_val < 0.0 or max_val > 1.0:
            raise RuntimeError(
                f"Probabilidades fora de [0, 1]: min={min_val:.6f}, max={max_val:.6f}"
            )

        mean_probs = {
            head: round(float(probs[idx].mean().item()), 6)
            for idx, head in enumerate(EXPECTED_HEAD_NAMES)
        }
        max_probs = {
            head: round(float(probs[idx].max().item()), 6)
            for idx, head in enumerate(EXPECTED_HEAD_NAMES)
        }
        return TCNInferenceResult(
            probabilities=probs,
            frames=int(probs.shape[1]),
            head_names=EXPECTED_HEAD_NAMES,
            mean_probs=mean_probs,
            max_probs=max_probs,
        )

    def smoke_infer_from_sha256(
        self,
        sha256_hex: str,
        *,
        duration_seconds: float = 1.0,
    ) -> TCNInferenceResult:
        """Executa inferência determinística completa (waveform -> Log-Mel -> TCN) a partir do SHA-256."""
        if duration_seconds <= 0.0:
            raise ValueError(f"duration_seconds deve ser > 0; recebido: {duration_seconds}")

        seed = seed_from_sha256(sha256_hex)
        num_samples = max(self.n_fft, int(round(self.sample_rate * duration_seconds)))

        with torch.inference_mode():
            generator = torch.Generator(device="cpu").manual_seed(seed)
            waveform = torch.randn((1, num_samples), generator=generator, dtype=torch.float32)
            if self.normalize_audio:
                waveform = _normalize_waveform_cpu(
                    waveform,
                    target_rms=self.target_rms,
                    max_peak=self.max_peak,
                )
            mel = self._mel_transform(waveform)
            log_mel = torch.log1p(torch.clamp(mel, min=0.0))

        return self.predict_proba(log_mel)


def load_tcn_model(
    model_path: str | Path,
    *,
    metadata_path: str | Path | None = None,
    verify_sha256: bool = True,
) -> LoadedTCNModel:
    """Carrega modelo TorchScript (.pt) e opcionalmente valida seu sidecar `.meta.json`."""
    pt_path = Path(model_path)
    if not pt_path.is_file():
        raise FileNotFoundError(f"Modelo TorchScript não encontrado: {pt_path}")

    resolved_meta_path: Path | None
    if metadata_path is not None:
        resolved_meta_path = Path(metadata_path)
    else:
        candidate_meta = pt_path.with_suffix(".meta.json")
        resolved_meta_path = candidate_meta if candidate_meta.is_file() else None

    metadata: TCNModelMetadata | None = None
    if resolved_meta_path is not None:
        metadata = TCNModelMetadata.from_json_file(resolved_meta_path)

    actual_sha256 = compute_file_sha256(pt_path)
    actual_size = int(pt_path.stat().st_size)

    if verify_sha256 and metadata is not None and actual_sha256 != metadata.model_sha256:
        raise ValueError(
            f"Integridade SHA-256 falhou para '{pt_path.name}': "
            f"esperado={metadata.model_sha256}, obtido={actual_sha256}"
        )

    script_module: torch.jit.ScriptModule = torch.jit.load(str(pt_path), map_location="cpu")
    script_module.eval()

    return LoadedTCNModel(
        model_path=pt_path,
        script_module=script_module,
        model_sha256=actual_sha256,
        model_size_bytes=actual_size,
        metadata=metadata,
        metadata_path=resolved_meta_path,
    )
