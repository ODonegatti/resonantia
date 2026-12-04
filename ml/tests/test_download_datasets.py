"""Testes unitários offline para resonantia_ml.data.download_datasets."""

from __future__ import annotations

import hashlib
import io
import tarfile
import urllib.error
import urllib.request
import zipfile
from pathlib import Path
from typing import Any

import pytest

from resonantia_ml.data.download_datasets import (
    ArchiveResource,
    compute_sha256,
    download_datasets,
    download_file_from_mirrors,
    main as cli_main,
    safe_extract_archive,
    verify_raw_dataset,
)


class _BytesResponse:
    """Resposta HTTP simulada para testes 100% offline."""

    def __init__(self, payload: bytes) -> None:
        self._stream = io.BytesIO(payload)

    def read(self, size: int = -1) -> bytes:
        return self._stream.read(size)

    def __enter__(self) -> _BytesResponse:
        return self

    def __exit__(self, *args: object) -> None:
        self._stream.close()


def _make_zip_bytes(files: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for name, data in files.items():
            zf.writestr(name, data)
    return buf.getvalue()


def _make_targz_bytes(files: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tf:
        for name, data in files.items():
            info = tarfile.TarInfo(name=name)
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def test_download_file_from_mirrors_fallback_and_idempotency(tmp_path: Path) -> None:
    payload = b"RESONANTIA_ARCHIVE_BYTES_" * 80
    expected_sha = hashlib.sha256(payload).hexdigest()
    calls: list[str] = []

    def fake_opener(req: urllib.request.Request, _timeout: float) -> Any:
        url = req.full_url
        calls.append(url)
        if "mirror1" in url:
            raise urllib.error.URLError("mirror1 indisponivel")
        return _BytesResponse(payload)

    dest = tmp_path / "archive.bin"
    path, skipped = download_file_from_mirrors(
        ("https://mirror1.example/a.bin", "https://mirror2.example/a.bin"),
        dest,
        expected_sha256=expected_sha,
        min_size_bytes=100,
        retries=1,
        opener=fake_opener,
    )
    assert path == dest
    assert skipped is False
    assert compute_sha256(dest) == expected_sha
    assert calls == ["https://mirror1.example/a.bin", "https://mirror2.example/a.bin"]

    # Segunda chamada com arquivo válido deve ser idempotente sem rede
    calls.clear()
    _, skipped_again = download_file_from_mirrors(
        ("https://mirror1.example/a.bin",),
        dest,
        expected_sha256=expected_sha,
        min_size_bytes=100,
        retries=1,
        opener=fake_opener,
    )
    assert skipped_again is True
    assert calls == []


def test_download_file_rejects_mismatched_sha256_and_cleans_part(tmp_path: Path) -> None:
    payload = b"corrupted-payload-bytes" * 20
    wrong_sha = "0" * 64

    def fake_opener(_req: urllib.request.Request, _timeout: float) -> Any:
        return _BytesResponse(payload)

    dest = tmp_path / "bad.bin"
    with pytest.raises(RuntimeError, match="SHA-256 divergente"):
        download_file_from_mirrors(
            ("https://mirror.example/bad.bin",),
            dest,
            expected_sha256=wrong_sha,
            min_size_bytes=10,
            retries=1,
            opener=fake_opener,
        )

    assert not dest.exists()
    assert not dest.with_name("bad.bin.part").exists()


def test_safe_extract_archive_blocks_zip_and_tar_path_traversal(tmp_path: Path) -> None:
    evil_zip = tmp_path / "evil.zip"
    evil_zip.write_bytes(_make_zip_bytes({"../escaped.txt": b"boom"}))
    with pytest.raises(ValueError, match="Path traversal"):
        safe_extract_archive(evil_zip, tmp_path / "out_zip")
    assert not (tmp_path / "escaped.txt").exists()

    evil_tar = tmp_path / "evil.tar.gz"
    evil_tar.write_bytes(_make_targz_bytes({"../../escaped_tar.txt": b"boom"}))
    with pytest.raises(ValueError, match="Path traversal"):
        safe_extract_archive(evil_tar, tmp_path / "out_tar")
    assert not (tmp_path / "escaped_tar.txt").exists()


def test_download_datasets_e2e_and_verify_only_cli(tmp_path: Path) -> None:
    ballroom_audio = _make_targz_bytes(
        {
            "BallroomData/Waltz/Track01.wav": b"RIFF0000" * 30,
            "BallroomData/Tango/Track02.wav": b"RIFF1111" * 30,
        }
    )
    ballroom_anns = _make_zip_bytes(
        {
            "BallroomAnnotations-master/README.md": b"# Ballroom",
            "BallroomAnnotations-master/Track01.beats": b"0.5 1\n1.0 2\n",
            "BallroomAnnotations-master/Track02.beats": b"0.4 1\n0.8 2\n",
        }
    )
    gtzan_audio = _make_targz_bytes(
        {
            "genres/blues/blues.00000.wav": b"RIFF2222" * 30,
        }
    )
    gtzan_anns = _make_zip_bytes(
        {
            "gtzan_tempo_beat-main/beats/blues/blues.00000.txt": b"0.5 1\n1.0 2\n",
            "gtzan_tempo_beat-main/tempo/blues/blues.00000.txt": b"120.0\n",
        }
    )

    payload_map = {
        "https://local.test/ballroom_audio.tar.gz": ballroom_audio,
        "https://local.test/ballroom_anns.zip": ballroom_anns,
        "https://local.test/gtzan_audio.tar.gz": gtzan_audio,
        "https://local.test/gtzan_anns.zip": gtzan_anns,
    }

    def fake_opener(req: urllib.request.Request, _timeout: float) -> Any:
        return _BytesResponse(payload_map[req.full_url])

    resources = {
        "ballroom": (
            ArchiveResource(
                name="ballroom_audio",
                filename="ballroom_audio.tar.gz",
                urls=("https://local.test/ballroom_audio.tar.gz",),
                extract_subdir="audio",
                sha256=hashlib.sha256(ballroom_audio).hexdigest(),
                min_size_bytes=20,
            ),
            ArchiveResource(
                name="ballroom_annotations",
                filename="ballroom_anns.zip",
                urls=("https://local.test/ballroom_anns.zip",),
                extract_subdir="annotations",
                sha256=hashlib.sha256(ballroom_anns).hexdigest(),
                min_size_bytes=20,
            ),
        ),
        "gtzan": (
            ArchiveResource(
                name="gtzan_audio",
                filename="gtzan_audio.tar.gz",
                urls=("https://local.test/gtzan_audio.tar.gz",),
                extract_subdir="audio",
                sha256=hashlib.sha256(gtzan_audio).hexdigest(),
                min_size_bytes=20,
            ),
            ArchiveResource(
                name="gtzan_annotations",
                filename="gtzan_anns.zip",
                urls=("https://local.test/gtzan_anns.zip",),
                extract_subdir="annotations",
                sha256=hashlib.sha256(gtzan_anns).hexdigest(),
                min_size_bytes=20,
            ),
        ),
    }

    raw_root = tmp_path / "raw"
    reports = download_datasets(
        datasets=("ballroom", "gtzan"),
        raw_root=raw_root,
        resources_override=resources,  # type: ignore[arg-type]
        opener=fake_opener,
    )
    assert len(reports) == 2
    assert reports[0].dataset == "ballroom"
    assert reports[0].audio_files_count == 2
    assert reports[0].annotation_files_count == 2
    assert reports[0].skipped_existing is False

    # tempo/blues/blues.00000.txt deve ser ignorado na contagem de anotações de beat
    assert reports[1].dataset == "gtzan"
    assert reports[1].audio_files_count == 1
    assert reports[1].annotation_files_count == 1

    # Reexecução idempotente não reextrai nem baixa novamente
    reports_repeat = download_datasets(
        datasets=("ballroom", "gtzan"),
        raw_root=raw_root,
        resources_override=resources,  # type: ignore[arg-type]
        opener=fake_opener,
    )
    assert all(r.skipped_existing for r in reports_repeat)

    # verify_raw_dataset + CLI --verify-only
    verified = verify_raw_dataset("ballroom", raw_root)
    assert verified.audio_files_count == 2
    assert cli_main(["--datasets", "ballroom", "--raw-dir", str(raw_root), "--verify-only"]) == 0
