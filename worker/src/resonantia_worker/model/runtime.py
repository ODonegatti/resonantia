"""Inicialização determinística de PyTorch + torchaudio CPU e smoke inference."""

from __future__ import annotations

import hashlib
from dataclasses import dataclass

import torch
import torchaudio

DEFAULT_SAMPLE_RATE: int = 22_050
DEFAULT_N_FFT: int = 1_024
DEFAULT_HOP_LENGTH: int = 256
DEFAULT_N_MELS: int = 80


@dataclass(frozen=True, slots=True)
class TorchRuntimeInfo:
    """Metadados do ambiente PyTorch CPU ativo no worker."""

    torch_version: str
    torchaudio_version: str
    device: str
    cuda_available: bool
    num_threads: int


@dataclass(frozen=True, slots=True)
class SmokeInferenceResult:
    """Saída determinística da execução smoke de MelSpectrogram em CPU."""

    seed: int
    mel_bins: int
    frames: int
    mean_energy: float
    fingerprint: str


def configure_torch_cpu(num_threads: int) -> TorchRuntimeInfo:
    """Configura paralelismo CPU do PyTorch e retorna metadados do runtime."""
    if num_threads < 1:
        raise ValueError(f"num_threads deve ser >= 1; recebido: {num_threads}")

    torch.set_num_threads(num_threads)
    return TorchRuntimeInfo(
        torch_version=str(torch.__version__),
        torchaudio_version=str(torchaudio.__version__),
        device="cpu",
        cuda_available=bool(torch.cuda.is_available()),
        num_threads=int(torch.get_num_threads()),
    )


def seed_from_sha256(sha256_hex: str) -> int:
    """Deriva uma seed inteira positiva determinística (63 bits) a partir do SHA-256."""
    normalized = sha256_hex.strip().lower()
    if not normalized:
        raise ValueError("sha256_hex não pode ser vazio")

    digest = hashlib.sha256(normalized.encode("utf-8")).digest()
    return int.from_bytes(digest[:8], byteorder="big", signed=False) & 0x7FFF_FFFF_FFFF_FFFF


def run_smoke_inference(
    sha256_hex: str,
    *,
    sample_rate: int = DEFAULT_SAMPLE_RATE,
    duration_seconds: float = 0.5,
) -> SmokeInferenceResult:
    """Executa passagem smoke determinística de Log-Mel Spectrogram em CPU.

    Valida `torch.inference_mode()`, `torchaudio.transforms.MelSpectrogram` com os
    hiperparâmetros oficiais do Blueprint (22.05 kHz, 80 bandas Mel, hop_length=256)
    e reprodutibilidade a partir da seed derivada do SHA-256.
    """
    if sample_rate < 1_000:
        raise ValueError(f"sample_rate inválido: {sample_rate}")
    if duration_seconds <= 0.0:
        raise ValueError(f"duration_seconds deve ser > 0; recebido: {duration_seconds}")

    seed = seed_from_sha256(sha256_hex)
    num_samples = max(DEFAULT_N_FFT, int(sample_rate * duration_seconds))

    with torch.inference_mode():
        generator = torch.Generator(device="cpu").manual_seed(seed)
        waveform = torch.randn((1, num_samples), generator=generator, dtype=torch.float32)

        mel_transform = torchaudio.transforms.MelSpectrogram(
            sample_rate=sample_rate,
            n_fft=DEFAULT_N_FFT,
            hop_length=DEFAULT_HOP_LENGTH,
            n_mels=DEFAULT_N_MELS,
        )
        log_mel = torch.log1p(mel_transform(waveform))

        mel_bins = int(log_mel.shape[1])
        frames = int(log_mel.shape[2])
        mean_energy = round(float(log_mel.mean().item()), 6)
        fingerprint_input = f"{seed}:{mel_bins}x{frames}:{mean_energy:.6f}"
        fingerprint = hashlib.sha256(fingerprint_input.encode("utf-8")).hexdigest()[:16]

    return SmokeInferenceResult(
        seed=seed,
        mel_bins=mel_bins,
        frames=frames,
        mean_energy=mean_energy,
        fingerprint=fingerprint,
    )
