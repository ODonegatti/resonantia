"""Gera charts EncounterChart JSON v1 reais (PyTorch TCN) e o catálogo CC0 em web/assets/demos/.

Uso dentro do container `resonantia-worker:runtime` ou `resonantia-worker:test`:
    python /repo/worker/scripts/build_demo_catalog.py \
        --manifest /repo/web/assets/demos/sources.json \
        --demos-dir /repo/web/assets/demos \
        --generated-at 2026-12-06T18:00:00Z
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from typing import Any

from resonantia_worker.chart.validator import validate_encounter_chart
from resonantia_worker.config import WorkerConfig
from resonantia_worker.model.runtime import configure_torch_cpu
from resonantia_worker.model.tcn_loader import load_tcn_model
from resonantia_worker.pipeline import generate_chart_from_file


def sha256_file(path: Path) -> str:
    """Calcula SHA-256 hexadecimal minúsculo em streaming."""
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(65536):
            digest.update(chunk)
    return digest.hexdigest()


def classify_difficulty(bpm: float, events_per_sec: float, drop_count: int) -> str:
    """Classifica dificuldade determinística a partir do chart real da TCN."""
    score = (bpm / 140.0) + (events_per_sec * 0.65) + (min(drop_count, 4) * 0.15)
    if score >= 2.35:
        return "HARD"
    if score >= 1.65:
        return "MEDIUM"
    return "EASY"


def build_catalog(
    manifest_path: Path,
    demos_dir: Path,
    *,
    model_path: Path,
    generated_at: str,
    torch_num_threads: int = 2,
) -> dict[str, Any]:
    """Processa todas as faixas CC0 do manifesto com a TCN TorchScript e grava catalog.json + CREDITS.md."""
    configure_torch_cpu(torch_num_threads)
    loaded_model = load_tcn_model(model_path, verify_sha256=True)
    model_version = (
        loaded_model.metadata.model_version if loaded_model.metadata is not None else "resonantia_tcn_v1"
    )

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    entries = manifest.get("tracks", [])
    if not isinstance(entries, list) or not entries:
        raise ValueError("Manifesto sources.json deve conter uma lista não-vazia em 'tracks'.")

    catalog_tracks: list[dict[str, Any]] = []
    credits_lines: list[str] = [
        "# Créditos & Licenças CC0 — Faixas Demo do RESONANTIA",
        "",
        "Todas as faixas abaixo possuem licença **CC0 1.0 Universal (Public Domain Dedication)** verificada na fonte original e foram analisadas localmente pela rede neural própria **ResonantiaTCN** (`worker/models/resonantia_tcn_v1.pt`). Nenhum áudio de datasets acadêmicos (`Ballroom` / `GTZAN`) é redistribuído aqui.",
        "",
        "| Faixa | Artista | Licença | BPM (TCN) | Duração | DROPs | Tamanho MP3 | SHA-256 | Fonte |",
        "| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- | :--- |",
    ]

    for item in entries:
        slug = str(item["id"]).strip()
        title = str(item["title"]).strip()
        artist = str(item["artist"]).strip()
        license_id = str(item.get("license", "CC0-1.0")).strip()
        source_url = str(item["source_url"]).strip()
        audio_filename = str(item["audio_file"]).strip()
        audio_path = demos_dir / audio_filename

        if not audio_path.is_file():
            raise FileNotFoundError(f"Áudio CC0 ausente: {audio_path}")

        file_sha256 = sha256_file(audio_path)
        output = generate_chart_from_file(
            audio_path,
            loaded_model=loaded_model,
            storage_dir=None,
            expected_sha256=file_sha256,
            title=title,
            artist=artist,
            generated_at=generated_at,
        )
        chart = output.chart
        validate_encounter_chart(chart)

        chart_filename = f"{slug}.chart.json"
        chart_path = demos_dir / chart_filename
        chart_path.write_text(
            json.dumps(chart, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )

        bpm = round(float(chart["bpm"]), 2)
        duration_sec = round(float(chart["track"]["duration_sec"]), 2)
        sections = chart.get("sections", [])
        events = chart.get("events", [])
        beats = chart.get("beats", [])
        onsets = chart.get("onsets", [])
        drop_count = sum(1 for sec in sections if sec.get("type") == "DROP")
        boss_phases = sum(1 for evt in events if evt.get("type") == "BOSS_PHASE")
        events_per_sec = len(events) / max(1.0, duration_sec)
        difficulty = classify_difficulty(bpm, events_per_sec, drop_count)
        size_bytes = audio_path.stat().st_size

        catalog_tracks.append(
            {
                "id": slug,
                "title": title,
                "artist": artist,
                "license": license_id,
                "source_url": source_url,
                "sha256": file_sha256,
                "bpm": bpm,
                "duration_sec": duration_sec,
                "difficulty": difficulty,
                "beats_count": len(beats),
                "onsets_count": len(onsets),
                "events_count": len(events),
                "drop_count": drop_count,
                "boss_phases": boss_phases,
                "size_bytes": size_bytes,
                "audio_url": f"./assets/demos/{audio_filename}",
                "chart_url": f"./assets/demos/{chart_filename}",
            }
        )

        mins = int(duration_sec) // 60
        secs = int(duration_sec) % 60
        size_mb = size_bytes / (1024 * 1024)
        credits_lines.append(
            f"| **{title}** | {artist} | `{license_id}` | `{bpm:.1f}` | `{mins:02d}:{secs:02d}` | `{drop_count}` | `{size_mb:.2f} MB` | `{file_sha256[:12]}…` | [OpenGameArt]({source_url}) |"
        )

    catalog = {
        "schema_version": "1.0",
        "generated_by": model_version,
        "model_sha256": loaded_model.model_sha256,
        "generated_at": generated_at,
        "tracks": catalog_tracks,
    }
    catalog_path = demos_dir / "catalog.json"
    catalog_path.write_text(
        json.dumps(catalog, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    credits_lines.extend(
        [
            "",
            f"Gerado deterministicamente com `{model_version}` (`SHA-256: {loaded_model.model_sha256}`) em `{generated_at}`.",
            "",
        ]
    )
    (demos_dir / "CREDITS.md").write_text("\n".join(credits_lines), encoding="utf-8")
    return catalog


def main() -> int:
    parser = argparse.ArgumentParser(description="Constrói catálogo CC0 pré-processado pela TCN")
    parser.add_argument("--manifest", required=True, help="Caminho para sources.json")
    parser.add_argument("--demos-dir", required=True, help="Diretório web/assets/demos")
    parser.add_argument("--model", default=None, help="Caminho do modelo .pt")
    parser.add_argument("--generated-at", default="2026-12-06T18:00:00Z", help="Timestamp ISO-8601 UTC")
    args = parser.parse_args()

    config = WorkerConfig.from_env()
    model_path = Path(args.model) if args.model else Path(config.model_path)
    catalog = build_catalog(
        Path(args.manifest),
        Path(args.demos_dir),
        model_path=model_path,
        generated_at=str(args.generated_at),
        torch_num_threads=config.torch_num_threads,
    )
    print(json.dumps(catalog, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
