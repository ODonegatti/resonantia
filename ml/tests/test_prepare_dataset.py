"""Testes unitários e E2E para resonantia_ml.data.prepare_dataset."""

from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
import torch

from resonantia_ml.data import (
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
    LogMelConfig,
    SplitRatios,
    SyntheticTrackConfig,
    TargetWideningConfig,
    build_frame_targets,
    generate_synthetic_track,
    parse_beat_text_annotation,
    parse_jams_annotation,
    prepare_datasets,
)
from resonantia_ml.data.prepare_dataset import main as cli_main


def _write_synthetic_wav_and_beats(
    wav_path: Path,
    ann_path: Path,
    *,
    seed: int,
    bpm: float,
    time_sig: str = "4/4",
    duration_sec: float = 4.0,
) -> tuple[np.ndarray, list[float]]:
    track = generate_synthetic_track(
        SyntheticTrackConfig(
            seed=seed,
            duration_sec=duration_sec,
            bpm=bpm,
            time_signature=time_sig,  # type: ignore[arg-type]
            lead_in_sec=0.25,
            enable_dynamic_sections=False,
        )
    )
    samples = track.waveform.squeeze(0).numpy()
    wav_path.parent.mkdir(parents=True, exist_ok=True)
    ann_path.parent.mkdir(parents=True, exist_ok=True)
    sf.write(str(wav_path), samples, DEFAULT_SAMPLE_RATE, subtype="PCM_16")

    downbeats_set = set(track.ground_truth.downbeats_ms)
    lines: list[str] = []
    pos = 1
    beats_per_bar = 4 if time_sig == "4/4" else 3
    for beat_ms in track.ground_truth.beats_ms:
        if beat_ms in downbeats_set:
            pos = 1
        lines.append(f"{beat_ms / 1000.0:.6f}\t{pos}")
        pos = (pos % beats_per_bar) + 1
    ann_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return samples, list(track.ground_truth.beats_ms)


def test_parse_beat_text_and_jams_annotations(tmp_path: Path) -> None:
    two_col = tmp_path / "track.beats"
    two_col.write_text(
        "# comentario\n0.500 1\n1.000 2\n1.500 3\n2.000 4\n2.500 1\n",
        encoding="utf-8",
    )
    parsed_2 = parse_beat_text_annotation(two_col)
    assert parsed_2.has_beat is True
    assert parsed_2.has_downbeat is True
    assert parsed_2.has_onset is False
    assert parsed_2.beats_ms == (500.0, 1000.0, 1500.0, 2000.0, 2500.0)
    assert parsed_2.downbeats_ms == (500.0, 2500.0)

    one_col = tmp_path / "free_meter.txt"
    one_col.write_text("0.400\n0.850\n1.300\n", encoding="utf-8")
    parsed_1 = parse_beat_text_annotation(one_col)
    assert parsed_1.has_beat is True
    assert parsed_1.has_downbeat is False
    assert parsed_1.downbeats_ms == ()
    assert parsed_1.beats_ms == (400.0, 850.0, 1300.0)

    jams_file = tmp_path / "sample.jams"
    jams_file.write_text(
        json.dumps(
            {
                "annotations": [
                    {
                        "namespace": "beat_position",
                        "data": [
                            {"time": 0.5, "duration": 0.0, "value": {"position": 1}},
                            {"time": 1.0, "duration": 0.0, "value": {"position": 2}},
                        ],
                    },
                    {
                        "namespace": "onset",
                        "data": [
                            {"time": 0.5, "duration": 0.0, "value": None},
                            {"time": 0.75, "duration": 0.0, "value": None},
                        ],
                    },
                ]
            }
        ),
        encoding="utf-8",
    )
    parsed_jams = parse_jams_annotation(jams_file)
    assert parsed_jams.has_beat is True
    assert parsed_jams.has_downbeat is True
    assert parsed_jams.has_onset is True
    assert parsed_jams.downbeats_ms == (500.0,)
    assert parsed_jams.onsets_ms == (500.0, 750.0)


def test_build_frame_targets_widening_and_masks() -> None:
    cfg = LogMelConfig()
    wid = TargetWideningConfig(radius=2, weights=(1.0, 0.5, 0.25))
    center_frame = 20
    center_ms = cfg.frame_to_time(center_frame) * 1000.0

    targets, mask = build_frame_targets(
        num_frames=60,
        beats_ms=(center_ms,),
        downbeats_ms=(center_ms,),
        onsets_ms=(center_ms,),
        has_beat=True,
        has_downbeat=False,
        has_onset=True,
        mel_config=cfg,
        widening=wid,
    )
    assert targets.shape == (3, 60)
    assert targets.dtype == torch.float32
    assert torch.equal(mask, torch.tensor([1.0, 0.0, 1.0], dtype=torch.float32))

    # Canal beat: pico exato 1.0 em center_frame e decaimento 0.5 / 0.25
    assert math.isclose(float(targets[0, center_frame].item()), 1.0, abs_tol=1e-6)
    assert math.isclose(float(targets[0, center_frame - 1].item()), 0.5, abs_tol=1e-6)
    assert math.isclose(float(targets[0, center_frame + 1].item()), 0.5, abs_tol=1e-6)
    assert math.isclose(float(targets[0, center_frame - 2].item()), 0.25, abs_tol=1e-6)
    assert math.isclose(float(targets[0, center_frame + 2].item()), 0.25, abs_tol=1e-6)
    assert float(targets[0, center_frame + 3].item()) == 0.0

    # Canal downbeat desabilitado permanece zerado
    assert float(targets[1].max().item()) == 0.0
    # Canal onset habilitado recebe widening igual ao beat
    assert torch.equal(targets[0], targets[2])


def test_split_ratios_and_widening_validation() -> None:
    with pytest.raises(ValueError):
        SplitRatios(train=0.7, val=0.2, test=0.2)
    with pytest.raises(ValueError):
        TargetWideningConfig(radius=2, weights=(1.0, 0.5))


def test_prepare_datasets_e2e_anti_leakage_corrupted_dedup_and_weights_only_load(
    tmp_path: Path,
) -> None:
    raw_root = tmp_path / "raw"
    out_dir = tmp_path / "processed"

    # 1. Mini Ballroom: 2 gêneros x 4 faixas distintas com .beats flat (layout CPJKU)
    for g_idx, genre in enumerate(("Waltz", "Tango")):
        time_sig = "3/4" if genre == "Waltz" else "4/4"
        for i in range(4):
            stem = f"Media-{g_idx}{i:03d}"
            _write_synthetic_wav_and_beats(
                raw_root / "ballroom" / "audio" / "BallroomData" / genre / f"{stem}.wav",
                raw_root / "ballroom" / "annotations" / "BallroomAnnotations-master" / f"{stem}.beats",
                seed=100 + g_idx * 20 + i,
                bpm=88.0 + g_idx * 35.0 + i * 8.0,
                time_sig=time_sig,
                duration_sec=3.5,
            )

    # 2. Mini GTZAN: 2 gêneros x 4 faixas + 1 corrompida (jazz.00054) + 1 duplicata SHA + 1 quase-duplicata
    # Usa o layout real `gtzan_tempo_beat` (`gtzan_<genre>_<id>.beats`) e inclui arquivos macOS AppleDouble `._*.wav`
    base_samples = np.empty(0, dtype=np.float32)
    for g_idx, genre in enumerate(("blues", "jazz")):
        for i in range(4):
            stem = f"{genre}.{i:05d}"
            ann_name = f"gtzan_{genre}_{i:05d}.beats" if genre == "blues" else f"{stem}.txt"
            samples, _ = _write_synthetic_wav_and_beats(
                raw_root / "gtzan" / "audio" / "genres" / genre / f"{stem}.wav",
                raw_root / "gtzan" / "annotations" / "gtzan_tempo_beat-main" / "beats" / genre / ann_name,
                seed=300 + g_idx * 20 + i,
                bpm=92.0 + g_idx * 30.0 + i * 11.0,
                time_sig="4/4",
                duration_sec=3.5,
            )
            # Simula arquivo macOS AppleDouble (deve ser ignorado silenciosamente)
            (raw_root / "gtzan" / "audio" / "genres" / genre / f"._{stem}.wav").write_bytes(b"\x00\x05\x16\x07")
            if genre == "blues" and i == 0:
                base_samples = samples

    # Arquivo corrompido clássico do GTZAN
    corrupted_wav = raw_root / "gtzan" / "audio" / "genres" / "jazz" / "jazz.00054.wav"
    corrupted_wav.write_bytes(b"NOT_A_VALID_WAV_HEADER")
    corrupted_ann = (
        raw_root / "gtzan" / "annotations" / "gtzan_tempo_beat-main" / "beats" / "jazz" / "jazz.00054.txt"
    )
    corrupted_ann.write_text("0.5 1\n1.0 2\n", encoding="utf-8")

    # Duplicata exata SHA-256 de blues.00000.wav
    dup_wav = raw_root / "gtzan" / "audio" / "genres" / "blues" / "blues.00099.wav"
    dup_wav.write_bytes((raw_root / "gtzan" / "audio" / "genres" / "blues" / "blues.00000.wav").read_bytes())
    (
        raw_root / "gtzan" / "annotations" / "gtzan_tempo_beat-main" / "beats" / "blues" / "blues.00099.txt"
    ).write_text("0.5 1\n1.0 2\n", encoding="utf-8")

    # Quase-duplicata acústica (mesmo sinal + ruído minúsculo -65 dB -> SHA diferente, perfil Log-Mel igual)
    rng = np.random.default_rng(77)
    near_dup_samples = np.clip(
        base_samples + (10.0 ** (-65.0 / 20.0)) * rng.standard_normal(base_samples.shape[0]),
        -0.99,
        0.99,
    ).astype(np.float32)
    near_dup_wav = raw_root / "gtzan" / "audio" / "genres" / "blues" / "blues.00098.wav"
    sf.write(str(near_dup_wav), near_dup_samples, DEFAULT_SAMPLE_RATE, subtype="PCM_16")
    (
        raw_root / "gtzan" / "annotations" / "gtzan_tempo_beat-main" / "beats" / "blues" / "blues.00098.txt"
    ).write_text("0.5 1\n1.0 2\n", encoding="utf-8")

    manifest = prepare_datasets(
        raw_root=raw_root,
        output_dir=out_dir,
        datasets=("ballroom", "gtzan", "synthetic"),
        num_synthetic_tracks=6,
        synthetic_base_seed=2000,
        synthetic_duration_range_sec=(3.5, 4.5),
        seed=42,
    )

    assert (out_dir / "manifest.json").is_file()
    summary = manifest["summary"]
    assert summary["by_dataset"]["ballroom"] == 8
    assert summary["by_dataset"]["gtzan"] == 9  # 8 originais + 1 quase-duplicata agrupada
    assert summary["by_dataset"]["synthetic"] == 6
    assert summary["skipped_tracks_count"] == 2  # jazz.00054 corrompido + blues.00099 dup SHA

    skipped_reasons = " | ".join(item["reason"] for item in manifest["skipped_tracks"])
    assert "decode_error" in skipped_reasons
    assert "duplicate_sha256" in skipped_reasons

    # Verifica zero vazamento entre train, val e test (track_uid, sha256 e leakage_group_id)
    tracks = manifest["tracks"]
    by_split = {sp: [t for t in tracks if t["split"] == sp] for sp in ("train", "val", "test")}
    assert all(len(by_split[sp]) > 0 for sp in ("train", "val", "test"))

    for key in ("track_uid", "audio_sha256", "leakage_group_id"):
        sets = [set(t[key] for t in by_split[sp]) for sp in ("train", "val", "test")]
        assert sets[0].isdisjoint(sets[1]), f"Vazamento train/val em {key}"
        assert sets[0].isdisjoint(sets[2]), f"Vazamento train/test em {key}"
        assert sets[1].isdisjoint(sets[2]), f"Vazamento val/test em {key}"

    # blues.00000 e blues.00098 (quase-duplicata) devem estar no mesmo grupo e mesmo split
    t_orig = next(t for t in tracks if t["track_uid"].endswith("blues.00000"))
    t_near = next(t for t in tracks if t["track_uid"].endswith("blues.00098"))
    assert t_orig["leakage_group_id"] == t_near["leakage_group_id"]
    assert t_orig["split"] == t_near["split"]

    # Carregamento seguro PyTorch 2.6 (weights_only=True) de cada dataset
    for ds_name, expected_mask in (
        ("ballroom", [1.0, 1.0, 0.0]),
        ("gtzan", [1.0, 1.0, 0.0]),
        ("synthetic", [1.0, 1.0, 1.0]),
    ):
        entry = next(t for t in tracks if t["dataset"] == ds_name)
        bundle = torch.load(out_dir / entry["tensor_path"], weights_only=True)
        assert bundle["log_mel"].shape[0] == 1
        assert bundle["log_mel"].shape[1] == DEFAULT_N_MELS
        assert bundle["targets"].shape == (3, bundle["log_mel"].shape[2])
        assert bundle["mask"].tolist() == expected_mask
        assert float(bundle["targets"].min().item()) >= 0.0
        assert float(bundle["targets"].max().item()) <= 1.0
        assert bundle["beats_ms"].numel() > 0

    # Determinismo de splits em reexecução
    out_dir_2 = tmp_path / "processed_repeat"
    manifest_2 = prepare_datasets(
        raw_root=raw_root,
        output_dir=out_dir_2,
        datasets=("ballroom", "gtzan", "synthetic"),
        num_synthetic_tracks=6,
        synthetic_base_seed=2000,
        synthetic_duration_range_sec=(3.5, 4.5),
        seed=42,
    )
    splits_1 = {t["track_uid"]: t["split"] for t in manifest["tracks"]}
    splits_2 = {t["track_uid"]: t["split"] for t in manifest_2["tracks"]}
    assert splits_1 == splits_2

    # Smoke do CLI em modo synthetic-only
    cli_out = tmp_path / "cli_processed"
    rc = cli_main(
        [
            "--datasets",
            "synthetic",
            "--num-synthetic",
            "3",
            "--output-dir",
            str(cli_out),
        ]
    )
    assert rc == 0
    assert (cli_out / "manifest.json").is_file()
