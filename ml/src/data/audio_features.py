"""Decodificação determinística de áudio e extração de Log-Mel Spectrogram (torchaudio).

Hiperparâmetros oficiais do Blueprint RESONANTIA (paridade exata com /worker):
  - sample_rate = 22_050 Hz (mono)
  - n_fft       = 1_024
  - hop_length  = 256 (~11.61 ms/frame)
  - n_mels      = 80
  - compressão  = torch.log1p(mel)
"""

from __future__ import annotations

import hashlib
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import numpy as np
import soundfile as sf
import torch
import torchaudio

DEFAULT_SAMPLE_RATE: int = 22_050
DEFAULT_N_FFT: int = 1_024
DEFAULT_HOP_LENGTH: int = 256
DEFAULT_N_MELS: int = 80
DEFAULT_F_MIN: float = 0.0
DEFAULT_F_MAX: float | None = None
DEFAULT_TARGET_RMS: float = 0.1
DEFAULT_MAX_PEAK: float = 0.99


@dataclass(frozen=True, slots=True)
class LogMelConfig:
    """Configuração imutável do extrator Log-Mel compartilhado entre treino e inferência."""

    sample_rate: int = DEFAULT_SAMPLE_RATE
    n_fft: int = DEFAULT_N_FFT
    hop_length: int = DEFAULT_HOP_LENGTH
    n_mels: int = DEFAULT_N_MELS
    f_min: float = DEFAULT_F_MIN
    f_max: float | None = DEFAULT_F_MAX
    normalize_audio: bool = True
    target_rms: float = DEFAULT_TARGET_RMS
    max_peak: float = DEFAULT_MAX_PEAK
    eps: float = 1e-8

    def __post_init__(self) -> None:
        if self.sample_rate < 8_000:
            raise ValueError(f"sample_rate deve ser >= 8000 Hz; recebido: {self.sample_rate}")
        if self.n_fft < 64:
            raise ValueError(f"n_fft deve ser >= 64; recebido: {self.n_fft}")
        if self.hop_length < 1 or self.hop_length > self.n_fft:
            raise ValueError(
                f"hop_length deve estar em [1, n_fft={self.n_fft}]; recebido: {self.hop_length}"
            )
        if self.n_mels < 8:
            raise ValueError(f"n_mels deve ser >= 8; recebido: {self.n_mels}")
        if self.f_min < 0.0:
            raise ValueError(f"f_min deve ser >= 0.0; recebido: {self.f_min}")
        nyquist = self.sample_rate / 2.0
        if self.f_max is not None and (self.f_max <= self.f_min or self.f_max > nyquist):
            raise ValueError(
                f"f_max deve estar em (f_min={self.f_min}, nyquist={nyquist}]; recebido: {self.f_max}"
            )
        if self.target_rms <= 0.0:
            raise ValueError(f"target_rms deve ser > 0; recebido: {self.target_rms}")
        if not (0.0 < self.max_peak <= 1.0):
            raise ValueError(f"max_peak deve estar em (0, 1]; recebido: {self.max_peak}")

    @property
    def frame_duration_sec(self) -> float:
        """Duração de cada frame temporal em segundos (~0.01161s com 256 / 22050)."""
        return float(self.hop_length) / float(self.sample_rate)

    @property
    def frames_per_second(self) -> float:
        """Taxa temporal em frames por segundo (~86.13 fps com 22050 / 256)."""
        return float(self.sample_rate) / float(self.hop_length)

    def time_to_frame(self, time_sec: float) -> int:
        """Converte timestamp em segundos para índice inteiro de frame mais próximo."""
        if time_sec < 0.0:
            return 0
        return int(round(time_sec * self.frames_per_second))

    def frame_to_time(self, frame_index: int) -> float:
        """Converte índice de frame para timestamp em segundos."""
        return float(max(0, frame_index)) * self.frame_duration_sec

    def to_dict(self) -> dict[str, Any]:
        """Serializa hiperparâmetros para gravação no sidecar meta.json do modelo."""
        return {
            "sample_rate": self.sample_rate,
            "n_fft": self.n_fft,
            "hop_length": self.hop_length,
            "n_mels": self.n_mels,
            "f_min": self.f_min,
            "f_max": self.f_max,
            "normalize_audio": self.normalize_audio,
            "target_rms": self.target_rms,
            "max_peak": self.max_peak,
            "frame_duration_sec": round(self.frame_duration_sec, 8),
        }

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> LogMelConfig:
        """Reconstrói LogMelConfig a partir de dicionário JSON."""
        return cls(
            sample_rate=int(payload.get("sample_rate", DEFAULT_SAMPLE_RATE)),
            n_fft=int(payload.get("n_fft", DEFAULT_N_FFT)),
            hop_length=int(payload.get("hop_length", DEFAULT_HOP_LENGTH)),
            n_mels=int(payload.get("n_mels", DEFAULT_N_MELS)),
            f_min=float(payload.get("f_min", DEFAULT_F_MIN)),
            f_max=float(payload["f_max"]) if payload.get("f_max") is not None else None,
            normalize_audio=bool(payload.get("normalize_audio", True)),
            target_rms=float(payload.get("target_rms", DEFAULT_TARGET_RMS)),
            max_peak=float(payload.get("max_peak", DEFAULT_MAX_PEAK)),
        )


@dataclass(frozen=True, slots=True)
class AudioMetadata:
    """Metadados objetivos do áudio decodificado e pré-processado."""

    sha256: str
    original_sample_rate: int
    original_channels: int
    sample_rate: int
    num_samples: int
    duration_sec: float
    peak_amplitude: float
    rms_amplitude: float


def compute_file_sha256(path: str | Path) -> str:
    """Calcula SHA-256 hexadecimal minúsculo em streaming para arquivos de áudio."""
    file_path = Path(path)
    if not file_path.is_file():
        raise FileNotFoundError(f"Arquivo de áudio não encontrado: {file_path}")

    hasher = hashlib.sha256()
    with file_path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def mix_to_mono(waveform: torch.Tensor) -> torch.Tensor:
    """Converte tensor de áudio [T] ou [C, T] para float32 mono [1, T] em CPU."""
    if waveform.numel() == 0:
        raise ValueError("Tensor de waveform não pode estar vazio.")

    tensor = waveform.detach().to(device="cpu", dtype=torch.float32)
    if tensor.ndim == 1:
        mono = tensor.unsqueeze(0)
    elif tensor.ndim == 2:
        mono = tensor.mean(dim=0, keepdim=True) if tensor.shape[0] > 1 else tensor
    else:
        raise ValueError(f"Waveform deve ter 1D [T] ou 2D [C, T]; shape recebido: {tuple(tensor.shape)}")

    if not torch.isfinite(mono).all():
        mono = torch.nan_to_num(mono, nan=0.0, posinf=0.0, neginf=0.0)
    return mono.contiguous()


def normalize_waveform(
    waveform: torch.Tensor,
    *,
    target_rms: float = DEFAULT_TARGET_RMS,
    max_peak: float = DEFAULT_MAX_PEAK,
    eps: float = 1e-8,
) -> torch.Tensor:
    """Aplica normalização RMS segura com limitador de pico (sem NaN em silêncio)."""
    mono = mix_to_mono(waveform)
    rms = float(torch.sqrt(torch.mean(mono * mono)).item())
    if rms < eps:
        return torch.zeros_like(mono)

    scaled = mono * (target_rms / rms)
    peak = float(scaled.abs().max().item())
    if peak > max_peak and peak > eps:
        scaled = scaled * (max_peak / peak)
    return scaled


def resample_waveform(waveform: torch.Tensor, orig_sr: int, target_sr: int) -> torch.Tensor:
    """Reamostra waveform mono [1, T] deterministicamente para target_sr."""
    if orig_sr < 1_000 or target_sr < 1_000:
        raise ValueError(f"Taxas de amostragem inválidas: orig_sr={orig_sr}, target_sr={target_sr}")

    mono = mix_to_mono(waveform)
    if orig_sr == target_sr:
        return mono
    with torch.inference_mode():
        return torchaudio.functional.resample(mono, orig_freq=orig_sr, new_freq=target_sr)


def _decode_with_ffmpeg(file_path: Path, target_sr: int) -> tuple[torch.Tensor, int, int]:
    """Fallback robusto via ffmpeg para MP3/OGG/M4A/AU quando soundfile/torchaudio falham."""
    ffmpeg_bin = shutil.which("ffmpeg")
    if ffmpeg_bin is None:
        raise RuntimeError(f"ffmpeg não encontrado no PATH para decodificar {file_path}")

    cmd = [
        ffmpeg_bin,
        "-nostdin",
        "-v",
        "error",
        "-i",
        str(file_path),
        "-f",
        "f32le",
        "-acodec",
        "pcm_f32le",
        "-ac",
        "1",
        "-ar",
        str(target_sr),
        "-",
    ]
    completed = subprocess.run(cmd, capture_output=True, check=False)
    if completed.returncode != 0 or not completed.stdout:
        stderr_msg = completed.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"ffmpeg falhou ao decodificar {file_path}: {stderr_msg}")

    samples = np.frombuffer(completed.stdout, dtype=np.float32).copy()
    if samples.size == 0:
        raise ValueError(f"Áudio decodificado via ffmpeg está vazio: {file_path}")
    return torch.from_numpy(samples).unsqueeze(0), target_sr, 1


def _decode_audio_raw(file_path: Path, target_sr: int) -> tuple[torch.Tensor, int, int]:
    """Decodifica arquivo de áudio tentando soundfile → torchaudio → ffmpeg."""
    errors: list[str] = []

    try:
        data, sr = sf.read(str(file_path), dtype="float32", always_2d=True)
        if data.size == 0:
            raise ValueError("Arquivo de áudio sem amostras.")
        waveform = torch.from_numpy(np.ascontiguousarray(data.T, dtype=np.float32))
        return waveform, int(sr), int(data.shape[1])
    except Exception as exc:  # noqa: BLE001
        errors.append(f"soundfile: {exc}")

    try:
        waveform, sr = torchaudio.load(str(file_path))
        if waveform.numel() == 0:
            raise ValueError("Arquivo de áudio sem amostras.")
        return waveform.to(dtype=torch.float32), int(sr), int(waveform.shape[0])
    except Exception as exc:  # noqa: BLE001
        errors.append(f"torchaudio: {exc}")

    try:
        return _decode_with_ffmpeg(file_path, target_sr)
    except Exception as exc:  # noqa: BLE001
        errors.append(f"ffmpeg: {exc}")

    joined = " | ".join(errors)
    raise RuntimeError(f"Não foi possível decodificar o áudio '{file_path}': {joined}")


def load_audio_mono(
    path: str | Path,
    *,
    target_sr: int = DEFAULT_SAMPLE_RATE,
    normalize: bool = True,
    target_rms: float = DEFAULT_TARGET_RMS,
    max_peak: float = DEFAULT_MAX_PEAK,
) -> tuple[torch.Tensor, AudioMetadata]:
    """Carrega qualquer WAV/MP3/OGG/FLAC/AU em [1, T] float32 mono a target_sr."""
    file_path = Path(path)
    if not file_path.is_file():
        raise FileNotFoundError(f"Arquivo de áudio não encontrado: {file_path}")

    sha256 = compute_file_sha256(file_path)
    raw_waveform, orig_sr, orig_channels = _decode_audio_raw(file_path, target_sr)

    mono = mix_to_mono(raw_waveform)
    resampled = resample_waveform(mono, orig_sr=orig_sr, target_sr=target_sr)
    processed = (
        normalize_waveform(resampled, target_rms=target_rms, max_peak=max_peak)
        if normalize
        else resampled
    )

    num_samples = int(processed.shape[-1])
    duration_sec = float(num_samples) / float(target_sr)
    peak_amp = float(processed.abs().max().item())
    rms_amp = float(torch.sqrt(torch.mean(processed * processed)).item())

    metadata = AudioMetadata(
        sha256=sha256,
        original_sample_rate=orig_sr,
        original_channels=orig_channels,
        sample_rate=target_sr,
        num_samples=num_samples,
        duration_sec=duration_sec,
        peak_amplitude=peak_amp,
        rms_amplitude=rms_amp,
    )
    return processed, metadata


def build_mel_transform(config: LogMelConfig | None = None) -> torchaudio.transforms.MelSpectrogram:
    """Instancia torchaudio.transforms.MelSpectrogram com hiperparâmetros oficiais."""
    cfg = config or LogMelConfig()
    return torchaudio.transforms.MelSpectrogram(
        sample_rate=cfg.sample_rate,
        n_fft=cfg.n_fft,
        hop_length=cfg.hop_length,
        n_mels=cfg.n_mels,
        f_min=cfg.f_min,
        f_max=cfg.f_max,
    )


def extract_log_mel(
    waveform: torch.Tensor,
    config: LogMelConfig | None = None,
    *,
    mel_transform: torchaudio.transforms.MelSpectrogram | None = None,
) -> torch.Tensor:
    """Extrai Log-Mel Spectrogram [1, n_mels, frames] float32 com torch.log1p.

    Mantém paridade numérica exata com worker/src/resonantia_worker/model/runtime.py.
    """
    cfg = config or LogMelConfig()
    mono = mix_to_mono(waveform)
    if cfg.normalize_audio:
        mono = normalize_waveform(
            mono,
            target_rms=cfg.target_rms,
            max_peak=cfg.max_peak,
            eps=cfg.eps,
        )

    transform = mel_transform if mel_transform is not None else build_mel_transform(cfg)
    with torch.inference_mode():
        mel = transform(mono)
        log_mel = torch.log1p(torch.clamp(mel, min=0.0))
    return log_mel.to(dtype=torch.float32).contiguous()


def extract_log_mel_from_file(
    path: str | Path,
    config: LogMelConfig | None = None,
    *,
    mel_transform: torchaudio.transforms.MelSpectrogram | None = None,
) -> tuple[torch.Tensor, AudioMetadata]:
    """Pipeline completo arquivo → waveform mono normalizado → Log-Mel [1, 80, T]."""
    cfg = config or LogMelConfig()
    waveform, metadata = load_audio_mono(
        path,
        target_sr=cfg.sample_rate,
        normalize=cfg.normalize_audio,
        target_rms=cfg.target_rms,
        max_peak=cfg.max_peak,
    )
    # Waveform já foi normalizado em load_audio_mono; evitamos renormalizar duplamente.
    extract_cfg = LogMelConfig(
        sample_rate=cfg.sample_rate,
        n_fft=cfg.n_fft,
        hop_length=cfg.hop_length,
        n_mels=cfg.n_mels,
        f_min=cfg.f_min,
        f_max=cfg.f_max,
        normalize_audio=False,
        target_rms=cfg.target_rms,
        max_peak=cfg.max_peak,
        eps=cfg.eps,
    )
    log_mel = extract_log_mel(waveform, extract_cfg, mel_transform=mel_transform)
    return log_mel, metadata
