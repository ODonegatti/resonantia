"""Download reproduzível, verificação de integridade e extração segura de datasets MIR.

Suporta os dois datasets públicos reais definidos na Sprint 2 do RESONANTIA:
  - Ballroom (áudio ISMIR 2004 UPF + anotações `.beats` CPJKU/BallroomAnnotations)
  - GTZAN Rhythm (áudio `genres.tar.gz` via Hugging Face mirror/fallback + anotações
    `TempoBeatDownbeat/gtzan_tempo_beat` ou `.jams` locais)

Todos os downloads usam streaming atômico (`.part`), validação de tamanho/SHA-256 e
extração protegida contra path traversal (Zip-Slip / Tar-Slip).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
import shutil
import tarfile
import time
import urllib.error
import urllib.request
import zipfile
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Literal

logger = logging.getLogger(__name__)

DatasetName = Literal["ballroom", "gtzan"]
SUPPORTED_DATASETS: tuple[DatasetName, ...] = ("ballroom", "gtzan")

AUDIO_EXTENSIONS: frozenset[str] = frozenset({".wav", ".au", ".mp3", ".ogg", ".flac"})
ANNOTATION_EXTENSIONS: frozenset[str] = frozenset({".beats", ".txt", ".jams"})
_IGNORED_TEXT_STEMS: frozenset[str] = frozenset({"readme", "license", "copying", "changes", "authors"})

DEFAULT_USER_AGENT: str = "RESONANTIA-ML-DatasetDownloader/1.0 (+https://github.com/ODonegatti)"


@dataclass(frozen=True, slots=True)
class ArchiveResource:
    """Especificação imutável de um pacote remoto (áudio ou anotações) com mirrors."""

    name: str
    filename: str
    urls: tuple[str, ...]
    extract_subdir: str
    sha256: str | None = None
    min_size_bytes: int = 1_024

    def __post_init__(self) -> None:
        if not self.name.strip():
            raise ValueError("ArchiveResource.name não pode ser vazio.")
        if not self.filename.strip():
            raise ValueError("ArchiveResource.filename não pode ser vazio.")
        if not self.urls:
            raise ValueError(f"ArchiveResource '{self.name}' precisa de ao menos uma URL.")
        if self.min_size_bytes < 1:
            raise ValueError(f"min_size_bytes deve ser >= 1; recebido: {self.min_size_bytes}")
        if self.sha256 is not None and len(self.sha256.strip()) != 64:
            raise ValueError(f"sha256 inválido (esperado 64 chars hex): {self.sha256!r}")


@dataclass(frozen=True, slots=True)
class DatasetDownloadReport:
    """Resumo objetivo de verificação/download de um dataset bruto em ml/datasets/raw/."""

    dataset: DatasetName
    raw_dir: Path
    audio_files_count: int
    annotation_files_count: int
    archives_verified: tuple[str, ...]
    skipped_existing: bool

    def to_dict(self) -> dict[str, Any]:
        """Serializa o relatório para logs estruturados ou JSON."""
        return {
            "dataset": self.dataset,
            "raw_dir": str(self.raw_dir),
            "audio_files_count": self.audio_files_count,
            "annotation_files_count": self.annotation_files_count,
            "archives_verified": list(self.archives_verified),
            "skipped_existing": self.skipped_existing,
        }


DEFAULT_DATASET_RESOURCES: dict[DatasetName, tuple[ArchiveResource, ...]] = {
    "ballroom": (
        ArchiveResource(
            name="ballroom_audio",
            filename="ballroom_data1.tar.gz",
            urls=("https://mtg.upf.edu/ismir2004/contest/tempoContest/data1.tar.gz",),
            extract_subdir="audio",
            sha256=None,
            min_size_bytes=5_000_000,
        ),
        ArchiveResource(
            name="ballroom_annotations",
            filename="BallroomAnnotations-master.zip",
            urls=(
                "https://github.com/CPJKU/BallroomAnnotations/archive/refs/heads/master.zip",
                "https://github.com/CPJKU/BallroomAnnotations/archive/refs/heads/main.zip",
            ),
            extract_subdir="annotations",
            sha256=None,
            min_size_bytes=10_000,
        ),
    ),
    "gtzan": (
        ArchiveResource(
            name="gtzan_audio",
            filename="genres.tar.gz",
            urls=(
                "https://huggingface.co/datasets/marsyas/gtzan/resolve/main/data/genres.tar.gz?download=true",
                "http://opihi.cs.uvic.ca/sound/genres.tar.gz",
            ),
            extract_subdir="audio",
            sha256=None,
            min_size_bytes=10_000_000,
        ),
        ArchiveResource(
            name="gtzan_annotations",
            filename="gtzan_tempo_beat-main.zip",
            urls=(
                "https://github.com/TempoBeatDownbeat/gtzan_tempo_beat/archive/refs/heads/main.zip",
                "https://github.com/TempoBeatDownbeat/gtzan_tempo_beat/archive/refs/heads/master.zip",
            ),
            extract_subdir="annotations",
            sha256=None,
            min_size_bytes=10_000,
        ),
    ),
}


def compute_sha256(path: str | Path) -> str:
    """Calcula SHA-256 hexadecimal minúsculo em streaming para qualquer arquivo."""
    file_path = Path(path)
    if not file_path.is_file():
        raise FileNotFoundError(f"Arquivo não encontrado para SHA-256: {file_path}")
    hasher = hashlib.sha256()
    with file_path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def _validate_archive_member_path(dest_root: Path, member_name: str) -> Path:
    """Garante que o caminho de destino de um membro de arquivo fique dentro de dest_root."""
    normalized = member_name.replace("\\", "/")
    if normalized.startswith("/") or normalized.startswith("../") or "/../" in normalized:
        raise ValueError(f"Path traversal detectado em membro do arquivo: {member_name!r}")

    # Bloqueia prefixo de drive Windows (ex.: C:/...)
    if len(normalized) >= 2 and normalized[1] == ":":
        raise ValueError(f"Caminho absoluto de drive detectado no arquivo: {member_name!r}")

    target = (dest_root / normalized).resolve()
    if not target.is_relative_to(dest_root):
        raise ValueError(f"Membro escapa do diretório de destino: {member_name!r}")
    return target


def safe_extract_archive(archive_path: str | Path, dest_dir: str | Path) -> int:
    """Extrai `.zip`, `.tar`, `.tar.gz` ou `.tgz` bloqueando path traversal e symlinks."""
    src = Path(archive_path)
    if not src.is_file():
        raise FileNotFoundError(f"Pacote para extração não encontrado: {src}")

    dest_root = Path(dest_dir).resolve()
    dest_root.mkdir(parents=True, exist_ok=True)
    extracted_files = 0
    lower_name = src.name.lower()

    if lower_name.endswith(".zip"):
        with zipfile.ZipFile(src, "r") as zf:
            for info in zf.infolist():
                if not info.filename or info.filename.endswith("/"):
                    _validate_archive_member_path(dest_root, info.filename.rstrip("/") or ".")
                    continue
                target = _validate_archive_member_path(dest_root, info.filename)
                target.parent.mkdir(parents=True, exist_ok=True)
                with zf.open(info, "r") as reader, target.open("wb") as writer:
                    shutil.copyfileobj(reader, writer, length=1 << 16)
                extracted_files += 1
        return extracted_files

    if lower_name.endswith((".tar.gz", ".tgz", ".tar")):
        with tarfile.open(src, "r:*") as tf:
            for member in tf.getmembers():
                if not member.name or member.name in (".", "./"):
                    continue
                if member.issym() or member.islnk() or member.isdev():
                    logger.warning("Ignorando link/dispositivo inseguro no tar: %s", member.name)
                    continue
                target = _validate_archive_member_path(dest_root, member.name)
                if member.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                    continue
                if member.isfile():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    extracted_stream = tf.extractfile(member)
                    if extracted_stream is not None:
                        with extracted_stream, target.open("wb") as writer:
                            shutil.copyfileobj(extracted_stream, writer, length=1 << 16)
                        extracted_files += 1
        return extracted_files

    raise ValueError(f"Formato de arquivo compactado não suportado: {src.name}")


def _verify_local_archive(
    path: Path,
    *,
    expected_sha256: str | None,
    min_size_bytes: int,
) -> tuple[bool, str]:
    """Verifica existência, tamanho mínimo e SHA-256 opcional de um arquivo local."""
    if not path.is_file():
        return False, "arquivo inexistente"
    size = path.stat().st_size
    if size < min_size_bytes:
        return False, f"tamanho {size} bytes < mínimo esperado {min_size_bytes}"
    if expected_sha256 is not None:
        actual = compute_sha256(path)
        if actual.lower() != expected_sha256.strip().lower():
            return False, f"sha256 divergente (esperado={expected_sha256}, obtido={actual})"
    return True, "ok"


def download_file_from_mirrors(
    urls: Sequence[str],
    dest_path: str | Path,
    *,
    expected_sha256: str | None = None,
    min_size_bytes: int = 1,
    timeout_sec: float = 60.0,
    retries: int = 2,
    force: bool = False,
    opener: Callable[[urllib.request.Request, float], Any] | None = None,
) -> tuple[Path, bool]:
    """Baixa arquivo em streaming atômico (`.part`) tentando mirrors em ordem.

    Retorna `(dest_path, skipped_existing)`.
    """
    target = Path(dest_path)
    target.parent.mkdir(parents=True, exist_ok=True)

    if not force and target.is_file():
        ok, reason = _verify_local_archive(
            target, expected_sha256=expected_sha256, min_size_bytes=min_size_bytes
        )
        if ok:
            return target, True
        logger.warning("Arquivo local '%s' inválido (%s); baixando novamente.", target.name, reason)

    open_fn = opener or (lambda req, timeout: urllib.request.urlopen(req, timeout=timeout))
    part_path = target.with_name(f"{target.name}.part")
    errors: list[str] = []

    for url in urls:
        for attempt in range(1, retries + 1):
            try:
                if part_path.exists():
                    part_path.unlink()
                request = urllib.request.Request(url, headers={"User-Agent": DEFAULT_USER_AGENT})
                hasher = hashlib.sha256()
                bytes_written = 0

                with open_fn(request, timeout_sec) as response, part_path.open("wb") as out_file:
                    while True:
                        chunk = response.read(1 << 16)
                        if not chunk:
                            break
                        out_file.write(chunk)
                        hasher.update(chunk)
                        bytes_written += len(chunk)

                if bytes_written < min_size_bytes:
                    raise ValueError(
                        f"Download truncado ({bytes_written} bytes < {min_size_bytes})"
                    )

                actual_sha = hasher.hexdigest()
                if expected_sha256 is not None and actual_sha != expected_sha256.strip().lower():
                    raise ValueError(
                        f"SHA-256 divergente para {target.name}: esperado={expected_sha256}, obtido={actual_sha}"
                    )

                part_path.replace(target)
                return target, False
            except Exception as exc:  # noqa: BLE001
                if part_path.exists():
                    part_path.unlink()
                errors.append(f"{url} (tentativa {attempt}/{retries}): {exc}")
                if attempt < retries:
                    time.sleep(min(2.0 * attempt, 5.0))

    joined = " | ".join(errors)
    raise RuntimeError(f"Falha ao baixar '{target.name}' de todos os mirrors: {joined}")


def _is_annotation_file(path: Path) -> bool:
    if path.suffix.lower() not in ANNOTATION_EXTENSIONS:
        return False
    if path.stem.lower() in _IGNORED_TEXT_STEMS:
        return False
    # Ignora arquivos de tempo escalar único na pasta tempo/ do gtzan_tempo_beat
    if "tempo" in {p.lower() for p in path.parts} and "beats" not in {p.lower() for p in path.parts}:
        return False
    return True


def verify_raw_dataset(
    dataset: DatasetName,
    raw_root: str | Path,
    *,
    archives_verified: Sequence[str] = (),
    skipped_existing: bool = True,
) -> DatasetDownloadReport:
    """Inspeciona ml/datasets/raw/<dataset> e contabiliza áudios e anotações válidos."""
    if dataset not in SUPPORTED_DATASETS:
        raise ValueError(f"Dataset não suportado: {dataset!r}. Esperado um de {SUPPORTED_DATASETS}")

    dataset_dir = Path(raw_root) / dataset
    if not dataset_dir.is_dir():
        return DatasetDownloadReport(
            dataset=dataset,
            raw_dir=dataset_dir,
            audio_files_count=0,
            annotation_files_count=0,
            archives_verified=tuple(archives_verified),
            skipped_existing=skipped_existing,
        )

    audio_count = 0
    ann_count = 0
    for item in dataset_dir.rglob("*"):
        if not item.is_file() or item.name.startswith("."):
            continue
        suffix = item.suffix.lower()
        if suffix in AUDIO_EXTENSIONS:
            audio_count += 1
        elif _is_annotation_file(item):
            ann_count += 1

    return DatasetDownloadReport(
        dataset=dataset,
        raw_dir=dataset_dir,
        audio_files_count=audio_count,
        annotation_files_count=ann_count,
        archives_verified=tuple(archives_verified),
        skipped_existing=skipped_existing,
    )


def download_datasets(
    datasets: Sequence[DatasetName] = SUPPORTED_DATASETS,
    raw_root: str | Path = Path("ml/datasets/raw"),
    *,
    force: bool = False,
    verify_only: bool = False,
    timeout_sec: float = 60.0,
    retries: int = 2,
    resources_override: dict[DatasetName, tuple[ArchiveResource, ...]] | None = None,
    opener: Callable[[urllib.request.Request, float], Any] | None = None,
) -> list[DatasetDownloadReport]:
    """Baixa, valida e extrai os datasets selecionados em raw_root."""
    root_path = Path(raw_root)
    archives_dir = root_path / "_archives"
    resource_map = resources_override or DEFAULT_DATASET_RESOURCES
    reports: list[DatasetDownloadReport] = []

    for dataset in datasets:
        if dataset not in SUPPORTED_DATASETS:
            raise ValueError(f"Dataset inválido: {dataset!r}. Esperado um de {SUPPORTED_DATASETS}")

        if verify_only:
            reports.append(verify_raw_dataset(dataset, root_path, skipped_existing=True))
            continue

        dataset_dir = root_path / dataset
        dataset_dir.mkdir(parents=True, exist_ok=True)
        verified_names: list[str] = []
        all_skipped = True

        for resource in resource_map[dataset]:
            archive_file = archives_dir / resource.filename
            downloaded_path, skipped = download_file_from_mirrors(
                resource.urls,
                archive_file,
                expected_sha256=resource.sha256,
                min_size_bytes=resource.min_size_bytes,
                timeout_sec=timeout_sec,
                retries=retries,
                force=force,
                opener=opener,
            )
            verified_names.append(resource.filename)

            extract_target = dataset_dir / resource.extract_subdir
            marker_file = extract_target / f".extracted_{resource.name}.ok"
            if force or not marker_file.is_file() or not skipped:
                safe_extract_archive(downloaded_path, extract_target)
                marker_file.write_text(compute_sha256(downloaded_path), encoding="utf-8")
                all_skipped = False

        reports.append(
            verify_raw_dataset(
                dataset,
                root_path,
                archives_verified=verified_names,
                skipped_existing=all_skipped,
            )
        )

    return reports


def _build_cli() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Baixa, verifica e extrai Ballroom e GTZAN Rhythm para ml/datasets/raw/."
    )
    parser.add_argument(
        "--datasets",
        nargs="+",
        choices=SUPPORTED_DATASETS,
        default=list(SUPPORTED_DATASETS),
        help="Datasets públicos a baixar/verificar.",
    )
    parser.add_argument(
        "--raw-dir",
        type=Path,
        default=Path("ml/datasets/raw"),
        help="Diretório raiz de saída dos arquivos brutos.",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Força re-download e re-extração mesmo se os arquivos já existirem.",
    )
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="Apenas verifica os arquivos já existentes em --raw-dir sem acessar a rede.",
    )
    parser.add_argument(
        "--timeout-sec",
        type=float,
        default=60.0,
        help="Timeout de conexão/leitura por tentativa em segundos.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
    args = _build_cli().parse_args(argv)
    reports = download_datasets(
        datasets=args.datasets,
        raw_root=args.raw_dir,
        force=args.force,
        verify_only=args.verify_only,
        timeout_sec=args.timeout_sec,
    )
    print(json.dumps([r.to_dict() for r in reports], indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
