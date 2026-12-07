"""Decodificação determinística de áudio (MP3/WAV/OGG), guardrails e extração Log-Mel.

Mantém paridade numérica exata com `ml/src/data/audio_features.py` sem importar `/ml`:
  - sample_rate = 22_050 Hz (mono)
  - n_fft       = 1_024
  - hop_length  = 256 (~11.61 ms/frame)
  - n_mels      = 80
  - compressão  = torch.log1p(torch.clamp(mel, min=0.0))
"""

from __future__ import annotations

import hashlib
import hmac
import math
import re
import shutil
import stat
import subprocess
from dataclasses import dataclass
from pathlib import Path, PurePosixPath, PureWindowsPath
from typing import TYPE_CHECKING, Any

import numpy as np
import soundfile as sf
import torch
import torchaudio

if TYPE_CHECKING:
    from resonantia_worker.model.tcn_loader import TCNModelMetadata

DEFAULT_SAMPLE_RATE: int = 22_050
DEFAULT_N_FFT: int = 1_024
DEFAULT_HOP_LENGTH: int = 256
DEFAULT_N_MELS: int = 80
DEFAULT_F_MIN: float = 0.0
DEFAULT_F_MAX: float | None = None
DEFAULT_TARGET_RMS: float = 0.1
DEFAULT_MAX_PEAK: float = 0.99
DEFAULT_MIN_DURATION_SEC: float = 1.0
DEFAULT_MAX_DURATION_SEC: float = 3_600.0
DEFAULT_FFMPEG_TIMEOUT_SEC: float = 120.0

_SHA256_HEX_RE = re.compile(r"^[0-9a-f]{64}$")


class AudioDecodeError(ValueError):
    """Erro base de validação/decodificação de áudio com código estruturado."""

    def __init__(self, message: str, *, error_code: str = "AUDIO_DECODE_ERROR") -> None:
        super().__init__(message)
        self.error_code = error_code


class AudioPathSecurityError(AudioDecodeError):
    """Caminho de áudio viola confinamento em `AUDIO_STORAGE_DIR` ou aponta para alvo inválido."""

    def __init__(self, message: str) -> None:
        super().__init__(message, error_code="INVALID_AUDIO_PATH")


class AudioFileNotFoundError(AudioDecodeError, FileNotFoundError):
    """Arquivo de áudio não encontrado no caminho confinado informado."""

    def __init__(self, message: str) -> None:
        super().__init__(message, error_code="AUDIO_FILE_NOT_FOUND")


class AudioIntegrityError(AudioDecodeError):
    """SHA-256 malformado ou divergente do arquivo armazenado."""

    def __init__(self, message: str, *, error_code: str = "SHA256_MISMATCH") -> None:
        super().__init__(message, error_code=error_code)


class AudioDurationError(AudioDecodeError):
    """Duração do áudio fora do intervalo suportado `[min_duration_sec, max_duration_sec]`."""

    def __init__(self, message: str) -> None:
        super().__init__(message, error_code="AUDIO_DURATION_OUT_OF_RANGE")


class AudioFormatError(AudioDecodeError):
    """Falha na decodificação de arquivo corrompido, vazio ou não suportado."""

    def __init__(self, message: str) -> None:
        super().__init__(message, error_code="AUDIO_DECODE_FAILED")


@dataclass(frozen=True, slots=True)
class AudioDecodeConfig:
    """Configuração imutável de decodificação, guardrails e extração Log-Mel do worker."""

    sample_rate: int = DEFAULT_SAMPLE_RATE
    n_fft: int = DEFAULT_N_FFT
    hop_length: int = DEFAULT_HOP_LENGTH
    n_mels: int = DEFAULT_N_MELS
    f_min: float = DEFAULT_F_MIN
    f_max: float | None = DEFAULT_F_MAX
    normalize_audio: bool = True
    target_rms: float = DEFAULT_TARGET_RMS
    max_peak: float = DEFAULT_MAX_PEAK
    min_duration_sec: float = DEFAULT_MIN_DURATION_SEC
    max_duration_sec: float = DEFAULT_MAX_DURATION_SEC
    ffmpeg_timeout_sec: float = DEFAULT_FFMPEG_TIMEOUT_SEC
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
        if not math.isfinite(self.min_duration_sec) or self.min_duration_sec <= 0.0:
            raise ValueError(
                f"min_duration_sec deve ser > 0; recebido: {self.min_duration_sec}"
            )
        if not math.isfinite(self.max_duration_sec) or self.max_duration_sec < self.min_duration_sec:
            raise ValueError(
                "max_duration_sec deve ser >= min_duration_sec; "
                f"recebido: {self.max_duration_sec} < {self.min_duration_sec}"
            )
        if not math.isfinite(self.ffmpeg_timeout_sec) or self.ffmpeg_timeout_sec <= 0.0:
            raise ValueError(
                f"ffmpeg_timeout_sec deve ser > 0; recebido: {self.ffmpeg_timeout_sec}"
            )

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

    @classmethod
    def from_model_metadata(
        cls,
        metadata: TCNModelMetadata,
        *,
        min_duration_sec: float = DEFAULT_MIN_DURATION_SEC,
        max_duration_sec: float = DEFAULT_MAX_DURATION_SEC,
        ffmpeg_timeout_sec: float = DEFAULT_FFMPEG_TIMEOUT_SEC,
    ) -> AudioDecodeConfig:
        """Constrói configuração alinhada ao sidecar `.meta.json` do modelo TCN carregado."""
        return cls(
            sample_rate=metadata.sample_rate,
            n_fft=metadata.n_fft,
            hop_length=metadata.hop_length,
            n_mels=metadata.n_mels,
            normalize_audio=metadata.normalize_audio,
            target_rms=metadata.target_rms,
            max_peak=metadata.max_peak,
            min_duration_sec=min_duration_sec,
            max_duration_sec=max_duration_sec,
            ffmpeg_timeout_sec=ffmpeg_timeout_sec,
        )

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> AudioDecodeConfig:
        """Reconstrói AudioDecodeConfig a partir de dicionário JSON."""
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
            min_duration_sec=float(payload.get("min_duration_sec", DEFAULT_MIN_DURATION_SEC)),
            max_duration_sec=float(payload.get("max_duration_sec", DEFAULT_MAX_DURATION_SEC)),
            ffmpeg_timeout_sec=float(
                payload.get("ffmpeg_timeout_sec", DEFAULT_FFMPEG_TIMEOUT_SEC)
            ),
        )


@dataclass(frozen=True, slots=True)
class DecodedAudioMetadata:
    """Metadados auditáveis do áudio decodificado e pré-processado no worker."""

    sha256: str
    file_size_bytes: int
    original_sample_rate: int
    original_channels: int
    sample_rate: int
    num_samples: int
    num_frames: int
    duration_sec: float
    frame_duration_sec: float
    peak_amplitude: float
    rms_amplitude: float
    is_silent: bool
    decoder_backend: str


@dataclass(frozen=True, slots=True)
class DecodedAudio:
    """Pacote completo retornado pela etapa de decodificação para TCN e extrator espectral."""

    waveform: torch.Tensor
    log_mel: torch.Tensor
    metadata: DecodedAudioMetadata
    config: AudioDecodeConfig


def validate_sha256_hex(sha256_hex: str) -> str:
    """Valida e normaliza string SHA-256 hexadecimal (64 dígitos)."""
    normalized = sha256_hex.strip().lower()
    if not _SHA256_HEX_RE.fullmatch(normalized):
        raise AudioIntegrityError(
            f"SHA-256 inválido (esperado 64 hex): {sha256_hex!r}",
            error_code="INVALID_SHA256",
        )
    return normalized


def compute_file_sha256(path: str | Path) -> str:
    """Calcula SHA-256 hexadecimal minúsculo em streaming para arquivos de áudio."""
    file_path = Path(path)
    if not file_path.is_file():
        raise AudioFileNotFoundError(f"Arquivo de áudio não encontrado: {file_path}")

    hasher = hashlib.sha256()
    with file_path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def resolve_confined_audio_path(audio_path: str | Path, storage_dir: str | Path) -> Path:
    """Resolve `audio_path` relativo com confinamento estrito dentro de `storage_dir`.

    Bloqueia path traversal (`..`), caminhos absolutos, bytes nulos, barras invertidas
    e symlinks que escapam do diretório raiz `AUDIO_STORAGE_DIR`.
    """
    if isinstance(audio_path, Path):
        if audio_path.is_absolute():
            raise AudioPathSecurityError(f"audio_path absoluto não permitido: {audio_path!r}")
        raw = audio_path.as_posix()
    else:
        raw = str(audio_path)

    if not raw or not raw.strip():
        raise AudioPathSecurityError("audio_path não pode ser vazio.")
    if "\x00" in raw:
        raise AudioPathSecurityError("audio_path contém byte nulo inválido.")
    if "\\" in raw:
        raise AudioPathSecurityError("audio_path deve usar apenas separadores POSIX ('/').")

    posix_rel = PurePosixPath(raw)
    if (
        raw.startswith("/")
        or posix_rel.is_absolute()
        or PureWindowsPath(raw).is_absolute()
        or (len(raw) >= 2 and raw[1] == ":")
    ):
        raise AudioPathSecurityError(f"audio_path absoluto não permitido: {raw!r}")

    raw_segments = raw.split("/")
    if any(seg == ".." for seg in raw_segments):
        raise AudioPathSecurityError(f"Path traversal detectado em audio_path: {raw!r}")

    clean_parts = [part for part in posix_rel.parts if part not in ("", ".")]
    if not clean_parts:
        raise AudioPathSecurityError(f"audio_path relativo inválido: {raw!r}")

    try:
        base_dir = Path(storage_dir).resolve(strict=True)
    except OSError as exc:
        raise AudioPathSecurityError(
            f"Diretório de armazenamento inválido ou inexistente: {storage_dir}"
        ) from exc

    if not base_dir.is_dir():
        raise AudioPathSecurityError(
            f"AUDIO_STORAGE_DIR deve ser um diretório válido: {base_dir}"
        )

    candidate = base_dir.joinpath(*clean_parts)
    try:
        resolved = candidate.resolve(strict=False)
    except OSError as exc:
        raise AudioPathSecurityError(f"Falha ao resolver audio_path '{raw}': {exc}") from exc

    if not resolved.is_relative_to(base_dir) or resolved == base_dir:
        raise AudioPathSecurityError(
            f"audio_path escapa do diretório confinado '{base_dir}': {raw!r}"
        )

    # Verifica existência antes de is_file, garantindo erro semântico correto
    try:
        file_stat = resolved.stat()
    except FileNotFoundError as exc:
        raise AudioFileNotFoundError(
            f"Arquivo de áudio não encontrado no storage: {raw!r}"
        ) from exc
    except OSError as exc:
        raise AudioPathSecurityError(
            f"Não foi possível inspecionar o caminho '{raw}': {exc}"
        ) from exc

    if not stat.S_ISREG(file_stat.st_mode):
        raise AudioPathSecurityError(
            f"audio_path deve apontar para arquivo regular válido: {raw!r}"
        )

    return resolved


def mix_to_mono(waveform: torch.Tensor) -> torch.Tensor:
    """Converte tensor de áudio `[T]` ou `[C, T]` para `float32` mono `[1, T]` em CPU."""
    if waveform.numel() == 0:
        raise ValueError("Tensor de waveform não pode estar vazio.")

    tensor = waveform.detach().to(device="cpu", dtype=torch.float32)
    if tensor.ndim == 1:
        mono = tensor.unsqueeze(0)
    elif tensor.ndim == 2:
        mono = tensor.mean(dim=0, keepdim=True) if tensor.shape[0] > 1 else tensor
    else:
        raise ValueError(
            f"Waveform deve ter 1D [T] ou 2D [C, T]; shape recebido: {tuple(tensor.shape)}"
        )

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
    """Reamostra waveform mono `[1, T]` deterministicamente para `target_sr`."""
    if orig_sr < 1_000 or target_sr < 1_000:
        raise AudioFormatError(
            f"Taxas de amostragem inválidas no áudio: orig_sr={orig_sr}, target_sr={target_sr}"
        )

    mono = mix_to_mono(waveform)
    if orig_sr == target_sr:
        return mono
    with torch.inference_mode():
        return torchaudio.functional.resample(mono, orig_freq=orig_sr, new_freq=target_sr)


def build_mel_transform(
    config: AudioDecodeConfig | None = None,
) -> torchaudio.transforms.MelSpectrogram:
    """Instancia `torchaudio.transforms.MelSpectrogram` com hiperparâmetros oficiais."""
    cfg = config or AudioDecodeConfig()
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
    config: AudioDecodeConfig | None = None,
    *,
    mel_transform: torchaudio.transforms.MelSpectrogram | None = None,
) -> torch.Tensor:
    """Extrai Log-Mel Spectrogram `[1, n_mels, frames]` float32 com `torch.log1p`."""
    cfg = config or AudioDecodeConfig()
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


def _decode_with_ffmpeg(
    file_path: Path,
    target_sr: int,
    *,
    max_duration_sec: float,
    timeout_sec: float,
) -> tuple[torch.Tensor, int, int, str]:
    """Fallback robusto via ffmpeg para MP3/OGG/M4A/AU com proteção de duração e timeout."""
    ffmpeg_bin = shutil.which("ffmpeg")
    if ffmpeg_bin is None:
        raise RuntimeError(f"ffmpeg não encontrado no PATH para decodificar {file_path.name}")

    # Limite levemente acima de max_duration_sec previne OOM enquanto preserva disparo do guardrail
    max_read_sec = f"{max_duration_sec + 1.0:.3f}"
    cmd = [
        ffmpeg_bin,
        "-nostdin",
        "-v",
        "error",
        "-i",
        str(file_path),
        "-vn",
        "-t",
        max_read_sec,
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
    try:
        completed = subprocess.run(cmd, capture_output=True, check=False, timeout=timeout_sec)
    except subprocess.TimeoutExpired as exc:
        raise RuntimeError(
            f"ffmpeg excedeu timeout de {timeout_sec:.1f}s ao decodificar {file_path.name}"
        ) from exc

    if completed.returncode != 0 or not completed.stdout:
        stderr_msg = completed.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"ffmpeg falhou ao decodificar {file_path.name}: {stderr_msg}")

    samples = np.frombuffer(completed.stdout, dtype=np.float32).copy()
    if samples.size == 0:
        raise ValueError(f"Áudio decodificado via ffmpeg está vazio: {file_path.name}")
    return torch.from_numpy(samples).unsqueeze(0), target_sr, 1, "ffmpeg"


def _precheck_header_duration(file_path: Path, max_duration_sec: float) -> None:
    """Rejeita rapidamente arquivos cujo cabeçalho indica duração muito acima do teto."""
    try:
        info = sf.info(str(file_path))
    except Exception:  # noqa: BLE001
        return

    if info.frames > 0 and info.samplerate > 0:
        header_duration = float(info.frames) / float(info.samplerate)
        if header_duration > max_duration_sec + 5.0:
            raise AudioDurationError(
                f"Duração no cabeçalho ({header_duration:.2f}s) excede o limite de "
                f"{max_duration_sec:.2f}s."
            )


def _decode_audio_raw(
    file_path: Path,
    target_sr: int,
    *,
    max_duration_sec: float,
    ffmpeg_timeout_sec: float,
) -> tuple[torch.Tensor, int, int, str]:
    """Decodifica arquivo de áudio tentando `soundfile -> torchaudio -> ffmpeg`."""
    _precheck_header_duration(file_path, max_duration_sec)
    errors: list[str] = []

    try:
        data, sr = sf.read(str(file_path), dtype="float32", always_2d=True)
        if data.size == 0:
            raise ValueError("Arquivo de áudio sem amostras.")
        waveform = torch.from_numpy(np.ascontiguousarray(data.T, dtype=np.float32))
        return waveform, int(sr), int(data.shape[1]), "soundfile"
    except Exception as exc:  # noqa: BLE001
        errors.append(f"soundfile: {exc}")

    try:
        waveform, sr = torchaudio.load(str(file_path))
        if waveform.numel() == 0:
            raise ValueError("Arquivo de áudio sem amostras.")
        return waveform.to(dtype=torch.float32), int(sr), int(waveform.shape[0]), "torchaudio"
    except Exception as exc:  # noqa: BLE001
        errors.append(f"torchaudio: {exc}")

    try:
        return _decode_with_ffmpeg(
            file_path,
            target_sr,
            max_duration_sec=max_duration_sec,
            timeout_sec=ffmpeg_timeout_sec,
        )
    except Exception as exc:  # noqa: BLE001
        errors.append(f"ffmpeg: {exc}")

    joined = " | ".join(errors)
    raise AudioFormatError(f"Não foi possível decodificar o áudio '{file_path.name}': {joined}")


def decode_audio_file(
    path: str | Path,
    *,
    expected_sha256: str | None = None,
    config: AudioDecodeConfig | None = None,
    mel_transform: torchaudio.transforms.MelSpectrogram | None = None,
) -> DecodedAudio:
    """Valida SHA-256, decodifica `MP3/WAV/OGG` e extrai waveform + Log-Mel determinístico."""
    cfg = config or AudioDecodeConfig()
    file_path = Path(path)
    if not file_path.is_file():
        raise AudioFileNotFoundError(f"Arquivo de áudio não encontrado: {file_path}")

    actual_sha256 = compute_file_sha256(file_path)
    if expected_sha256 is not None:
        expected_clean = validate_sha256_hex(expected_sha256)
        if not hmac.compare_digest(actual_sha256, expected_clean):
            raise AudioIntegrityError(
                f"SHA-256 divergente para '{file_path.name}': "
                f"esperado={expected_clean}, obtido={actual_sha256}",
                error_code="SHA256_MISMATCH",
            )

    file_size_bytes = int(file_path.stat().st_size)
    if file_size_bytes <= 0:
        raise AudioFormatError(f"Arquivo de áudio está vazio (0 bytes): {file_path.name}")

    raw_waveform, orig_sr, orig_channels, backend = _decode_audio_raw(
        file_path,
        cfg.sample_rate,
        max_duration_sec=cfg.max_duration_sec,
        ffmpeg_timeout_sec=cfg.ffmpeg_timeout_sec,
    )

    mono = mix_to_mono(raw_waveform)
    resampled = resample_waveform(mono, orig_sr=orig_sr, target_sr=cfg.sample_rate)

    num_samples = int(resampled.shape[-1])
    duration_sec = float(num_samples) / float(cfg.sample_rate)
    if (
        not math.isfinite(duration_sec)
        or duration_sec < cfg.min_duration_sec
        or duration_sec > cfg.max_duration_sec
    ):
        raise AudioDurationError(
            f"Duração do áudio ({duration_sec:.3f}s) fora do intervalo permitido "
            f"[{cfg.min_duration_sec:.1f}s, {cfg.max_duration_sec:.1f}s]."
        )

    processed = (
        normalize_waveform(
            resampled,
            target_rms=cfg.target_rms,
            max_peak=cfg.max_peak,
            eps=cfg.eps,
        )
        if cfg.normalize_audio
        else resampled
    )

    # Waveform já foi normalizado acima; evitamos renormalizar duplamente ao extrair Log-Mel.
    mel_cfg = AudioDecodeConfig(
        sample_rate=cfg.sample_rate,
        n_fft=cfg.n_fft,
        hop_length=cfg.hop_length,
        n_mels=cfg.n_mels,
        f_min=cfg.f_min,
        f_max=cfg.f_max,
        normalize_audio=False,
        target_rms=cfg.target_rms,
        max_peak=cfg.max_peak,
        min_duration_sec=cfg.min_duration_sec,
        max_duration_sec=cfg.max_duration_sec,
        ffmpeg_timeout_sec=cfg.ffmpeg_timeout_sec,
        eps=cfg.eps,
    )
    log_mel = extract_log_mel(processed, mel_cfg, mel_transform=mel_transform)
    if not torch.isfinite(log_mel).all():
        raise AudioFormatError("Extração Log-Mel produziu valores não-finitos (NaN/Inf).")

    peak_amp = float(processed.abs().max().item())
    rms_amp = float(torch.sqrt(torch.mean(processed * processed)).item())
    is_silent = rms_amp < cfg.eps

    metadata = DecodedAudioMetadata(
        sha256=actual_sha256,
        file_size_bytes=file_size_bytes,
        original_sample_rate=orig_sr,
        original_channels=orig_channels,
        sample_rate=cfg.sample_rate,
        num_samples=num_samples,
        num_frames=int(log_mel.shape[-1]),
        duration_sec=duration_sec,
        frame_duration_sec=cfg.frame_duration_sec,
        peak_amplitude=peak_amp,
        rms_amplitude=rms_amp,
        is_silent=is_silent,
        decoder_backend=backend,
    )
    return DecodedAudio(
        waveform=processed,
        log_mel=log_mel,
        metadata=metadata,
        config=cfg,
    )


def decode_stored_audio(
    audio_path: str | Path,
    storage_dir: str | Path,
    *,
    expected_sha256: str | None = None,
    config: AudioDecodeConfig | None = None,
    mel_transform: torchaudio.transforms.MelSpectrogram | None = None,
) -> DecodedAudio:
    """Resolve `audio_path` confinado em `storage_dir`, valida SHA-256 e decodifica o áudio."""
    confined_path = resolve_confined_audio_path(audio_path, storage_dir)
    return decode_audio_file(
        confined_path,
        expected_sha256=expected_sha256,
        config=config,
        mel_transform=mel_transform,
    )
