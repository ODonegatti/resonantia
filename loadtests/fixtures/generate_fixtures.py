"""Gerador determinístico de fixtures de áudio MP3 para a suíte k6 (/loadtests).

Cria localmente (fora do Git, via seed fixa):
  - 12 faixas MP3 distintas de 120s (128 kbps, ~1.9 MB cada, BPMs variados 100-155)
    para o cenário `scale-workers.js` (1 vs 2 vs 4 workers PyTorch CPU reais);
  - 1 faixa MP3 válida de 3s (~48 KB) para `dedup-cache.js` (200 VUs concorrentes);
  - 1 faixa MP3 válida de 3s (~48 KB) para `leaderboard-stress.js` (150-300 VUs).

Uso dentro de `resonantia-worker:test`:
    python /repo/loadtests/fixtures/generate_fixtures.py --out-dir /repo/loadtests/fixtures
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import subprocess
import tempfile
from pathlib import Path
from typing import Any

import numpy as np
import soundfile as sf

SAMPLE_RATE = 22050


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(65536):
            digest.update(chunk)
    return digest.hexdigest()


def synthesize_musical_signal(
    *,
    duration_sec: float,
    bpm: float,
    seed: int,
    base_freq_hz: float,
) -> np.ndarray:
    """Sintetiza faixa musical percussiva + harmônica determinística para inferência real da TCN."""
    rng = np.random.default_rng(seed)
    n_samples = int(round(duration_sec * SAMPLE_RATE))
    t_all = np.arange(n_samples, dtype=np.float32) / float(SAMPLE_RATE)

    # Envoltória estrutural simulando CALM -> BUILDUP -> DROP -> COOLDOWN
    phase_norm = t_all / max(1.0, duration_sec)
    env_struct = np.where(
        phase_norm < 0.25,
        0.55,
        np.where(
            phase_norm < 0.45,
            0.75,
            np.where(phase_norm < 0.80, 1.0, 0.50),
        ),
    ).astype(np.float32)

    # Pad harmônico de órgão/baixo gótico variado por seed
    audio = (
        0.16 * np.sin(2.0 * math.pi * base_freq_hz * t_all)
        + 0.09 * np.sin(2.0 * math.pi * (base_freq_hz * 1.5) * t_all)
        + 0.05 * np.sin(2.0 * math.pi * (base_freq_hz * 2.0) * t_all)
    ).astype(np.float32) * env_struct

    beat_interval = 60.0 / bpm
    kick_len = int(0.11 * SAMPLE_RATE)
    t_k = np.arange(kick_len, dtype=np.float32) / float(SAMPLE_RATE)
    kick = (0.68 * np.exp(-t_k / 0.038) * np.sin(2.0 * math.pi * (110.0 - 55.0 * t_k / 0.11) * t_k)).astype(np.float32)

    snare_len = int(0.08 * SAMPLE_RATE)
    t_s = np.arange(snare_len, dtype=np.float32) / float(SAMPLE_RATE)
    noise_s = rng.standard_normal(snare_len).astype(np.float32)
    snare = (0.34 * np.exp(-t_s / 0.025) * noise_s).astype(np.float32)

    hat_len = int(0.03 * SAMPLE_RATE)
    t_h = np.arange(hat_len, dtype=np.float32) / float(SAMPLE_RATE)
    hat = (0.16 * np.exp(-t_h / 0.010) * rng.standard_normal(hat_len).astype(np.float32)).astype(np.float32)

    beat_idx = 0
    while True:
        t_beat = beat_idx * beat_interval
        if t_beat >= duration_sec:
            break
        start = int(round(t_beat * SAMPLE_RATE))
        end_k = min(n_samples, start + kick_len)
        gain = 1.0 if (beat_idx % 4 == 0) else 0.78
        audio[start:end_k] += kick[: end_k - start] * gain

        if beat_idx % 2 == 1:
            end_s = min(n_samples, start + snare_len)
            audio[start:end_s] += snare[: end_s - start]

        half_start = int(round((t_beat + beat_interval * 0.5) * SAMPLE_RATE))
        if half_start < n_samples:
            end_h = min(n_samples, half_start + hat_len)
            audio[half_start:end_h] += hat[: end_h - half_start]

        beat_idx += 1

    peak = float(np.max(np.abs(audio))) if audio.size else 1.0
    if peak > 0.0:
        audio = (audio / peak) * 0.90
    return audio.astype(np.float32)


def write_mp3_fixture(
    out_path: Path,
    *,
    duration_sec: float,
    bpm: float,
    seed: int,
    base_freq_hz: float,
    bitrate: str = "128k",
) -> dict[str, Any]:
    signal = synthesize_musical_signal(
        duration_sec=duration_sec,
        bpm=bpm,
        seed=seed,
        base_freq_hz=base_freq_hz,
    )
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        tmp_wav = Path(tmp.name)
    try:
        sf.write(str(tmp_wav), signal, SAMPLE_RATE, subtype="PCM_16")
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-v",
                "error",
                "-i",
                str(tmp_wav),
                "-codec:a",
                "libmp3lame",
                "-b:a",
                bitrate,
                "-ac",
                "1",
                "-ar",
                str(SAMPLE_RATE),
                "-write_xing",
                "0",
                "-fflags",
                "+bitexact",
                str(out_path),
            ],
            check=True,
        )
    finally:
        tmp_wav.unlink(missing_ok=True)

    return {
        "filename": out_path.name,
        "duration_sec": duration_sec,
        "bpm": bpm,
        "seed": seed,
        "size_bytes": out_path.stat().st_size,
        "sha256": sha256_file(out_path),
    }


def generate_all(out_dir: Path, *, scale_count: int = 12, scale_duration_sec: float = 120.0) -> dict[str, Any]:
    out_dir.mkdir(parents=True, exist_ok=True)
    scale_tracks: list[dict[str, Any]] = []
    for idx in range(1, scale_count + 1):
        bpm = 100.0 + ((idx - 1) * 5.0)
        freq = 82.41 + ((idx - 1) * 7.5)
        info = write_mp3_fixture(
            out_dir / f"scale_{idx:02d}.mp3",
            duration_sec=scale_duration_sec,
            bpm=bpm,
            seed=7000 + idx,
            base_freq_hz=freq,
            bitrate="128k",
        )
        scale_tracks.append(info)

    dedup_info = write_mp3_fixture(
        out_dir / "dedup_sample.mp3",
        duration_sec=3.0,
        bpm=124.0,
        seed=8101,
        base_freq_hz=110.0,
        bitrate="128k",
    )
    leaderboard_info = write_mp3_fixture(
        out_dir / "leaderboard_seed.mp3",
        duration_sec=3.0,
        bpm=130.0,
        seed=8202,
        base_freq_hz=123.47,
        bitrate="128k",
    )

    manifest = {
        "schema_version": "1.0",
        "scale_count": scale_count,
        "scale_duration_sec": scale_duration_sec,
        "scale_tracks": scale_tracks,
        "dedup_sample": dedup_info,
        "leaderboard_seed": leaderboard_info,
    }
    (out_dir / "fixtures_manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description="Gera fixtures determinísticas para k6")
    parser.add_argument("--out-dir", required=True, help="Diretório de saída loadtests/fixtures")
    parser.add_argument("--scale-count", type=int, default=12)
    parser.add_argument("--scale-duration-sec", type=float, default=120.0)
    args = parser.parse_args()

    manifest = generate_all(
        Path(args.out_dir),
        scale_count=args.scale_count,
        scale_duration_sec=args.scale_duration_sec,
    )
    print(
        json.dumps(
            {
                "generated_scale_tracks": len(manifest["scale_tracks"]),
                "scale_duration_sec": manifest["scale_duration_sec"],
                "dedup_size_bytes": manifest["dedup_sample"]["size_bytes"],
                "leaderboard_size_bytes": manifest["leaderboard_seed"]["size_bytes"],
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
