"""Testes unitários e de contrato HTTP para resonantia_worker.tiktok_extractor."""

from __future__ import annotations

import json
import subprocess
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote

import pytest

from resonantia_worker.tiktok_extractor import (
    ExtractedTikTokAudio,
    TikTokExtractionError,
    build_safe_filename,
    create_extractor_handler,
    extract_tiktok_audio,
    probe_tiktok_metadata,
    sanitize_mp3_cdr,
    select_target_bitrate_kbps,
    validate_tiktok_url,
)


@pytest.mark.parametrize(
    "valid_url",
    [
        "https://www.tiktok.com/@resonantia/video/7345678901234567890",
        "https://tiktok.com/@creator/video/7345678901234567890?is_from_webapp=1",
        "https://vm.tiktok.com/ZM8abc123/",
        "https://vt.tiktok.com/ZS8xyz999/",
        "https://m.tiktok.com/v/7345678901234567890.html",
    ],
)
def test_validate_tiktok_url_accepts_official_https_links(valid_url: str) -> None:
    assert validate_tiktok_url(f"  {valid_url}  ") == valid_url


@pytest.mark.parametrize(
    "bad_url",
    [
        "",
        "   ",
        "http://www.tiktok.com/@user/video/123",
        "https://127.0.0.1/video/123",
        "https://localhost/@user/video/123",
        "https://169.254.169.254/latest/meta-data/",
        "https://youtube.com/watch?v=dQw4w9WgXcQ",
        "https://evil-tiktok.com/@user/video/123",
        "https://tiktok.com.evil.com/@user/video/123",
        "https://user:pass@www.tiktok.com/@user/video/123",
        "https://www.tiktok.com:8443/@user/video/123",
        "https://www.tiktok.com/",
        "file:///etc/passwd",
        "https://www.tiktok.com/@user/video/" + ("1" * 600),
    ],
)
def test_validate_tiktok_url_blocks_ssrf_and_non_tiktok_domains(bad_url: str) -> None:
    with pytest.raises(TikTokExtractionError) as exc_info:
        validate_tiktok_url(bad_url)
    assert exc_info.value.status_code == 400


def test_extract_tiktok_audio_parses_mp3_and_metadata_from_temp_dir() -> None:
    fake_mp3 = b"ID3\x03\x00\x00\x00\x00\x00\x00fake-mp3-frame-payload"

    def fake_runner(cmd: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
        out_idx = cmd.index("-o") + 1
        out_template = Path(cmd[out_idx])
        tmp_dir = out_template.parent
        (tmp_dir / "track.mp3").write_bytes(fake_mp3)
        (tmp_dir / "track.info.json").write_text(
            json.dumps(
                {
                    "id": "7345678901",
                    "track": "Cathedral Phonk Edit",
                    "artist": "DJ Vitral",
                    "duration": 42.5,
                }
            ),
            encoding="utf-8",
        )
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

    result = extract_tiktok_audio(
        "https://www.tiktok.com/@djvitral/video/7345678901",
        runner=fake_runner,
    )

    assert result.audio_bytes == fake_mp3
    assert result.content_type == "audio/mpeg"
    assert result.title == "Cathedral Phonk Edit"
    assert result.artist == "DJ Vitral"
    assert result.duration_sec == pytest.approx(42.5)
    assert result.filename.endswith(".mp3")


def test_extract_tiktok_audio_rejects_oversized_or_too_long_or_captcha_errors() -> None:
    def runner_too_long(cmd: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
        tmp_dir = Path(cmd[cmd.index("-o") + 1]).parent
        (tmp_dir / "track.mp3").write_bytes(b"ID3" + b"\x00" * 100)
        (tmp_dir / "track.info.json").write_text(json.dumps({"duration": 900}), encoding="utf-8")
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

    with pytest.raises(TikTokExtractionError) as exc_long:
        extract_tiktok_audio(
            "https://vm.tiktok.com/ZM8abc/",
            max_duration_sec=600,
            runner=runner_too_long,
        )
    assert exc_long.value.error_code == "TIKTOK_DURATION_EXCEEDED"

    def runner_captcha(cmd: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
        return subprocess.CompletedProcess(cmd, 1, stdout="", stderr="ERROR: TikTok requested captcha verification")

    with pytest.raises(TikTokExtractionError) as exc_cap:
        extract_tiktok_audio("https://vm.tiktok.com/ZM8abc/", runner=runner_captcha)
    assert exc_cap.value.status_code == 422
    assert exc_cap.value.error_code == "TIKTOK_VERIFICATION_REQUIRED"


def test_http_handler_serves_health_extract_audio_and_errors() -> None:
    def stub_extractor(url: str, **_kwargs: object) -> ExtractedTikTokAudio:
        if "broken" in url:
            raise TikTokExtractionError("Vídeo privado.", status_code=422, error_code="TIKTOK_VIDEO_UNAVAILABLE")
        return ExtractedTikTokAudio(
            audio_bytes=b"ID3hello-tiktok",
            content_type="audio/mpeg",
            filename="musica_gotica.mp3",
            title="Música Gótica",
            artist="Orfeu",
            duration_sec=31.2,
        )

    server = ThreadingHTTPServer(("127.0.0.1", 0), create_extractor_handler(stub_extractor))
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()

    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=3) as resp:
            assert resp.status == 200
            health = json.loads(resp.read().decode("utf-8"))
            assert health["status"] == "UP"

        req_ok = urllib.request.Request(
            f"http://127.0.0.1:{port}/extract",
            data=json.dumps({"url": "https://vm.tiktok.com/ZM8ok/"}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req_ok, timeout=3) as resp:
            assert resp.status == 200
            assert resp.headers["Content-Type"] == "audio/mpeg"
            assert unquote(resp.headers["X-Track-Title"]) == "Música Gótica"
            assert unquote(resp.headers["X-Track-Artist"]) == "Orfeu"
            assert resp.headers["X-Track-Duration-Sec"] == "31.20"
            assert resp.read() == b"ID3hello-tiktok"

        req_err = urllib.request.Request(
            f"http://127.0.0.1:{port}/extract",
            data=json.dumps({"url": "https://vm.tiktok.com/broken/"}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with pytest.raises(urllib.error.HTTPError) as http_err:
            urllib.request.urlopen(req_err, timeout=3)
        assert http_err.value.code == 422
        err_body = json.loads(http_err.value.read().decode("utf-8"))
        assert err_body["code"] == "TIKTOK_VIDEO_UNAVAILABLE"
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2)


def test_build_safe_filename_sanitizes_unicode_and_symbols() -> None:
    assert build_safe_filename("Vitral #1 / Drop!", "12345") == "Vitral_1_Drop.mp3"
    assert build_safe_filename("!!!", "abc99") == "tiktok_abc99.mp3"


def test_real_ffmpeg_cdr_strips_id3_and_blocks_adversarial_polyglot_containers(tmp_path: Path) -> None:
    import shutil

    if shutil.which("ffmpeg") is None or shutil.which("ffprobe") is None:
        pytest.skip("ffmpeg/ffprobe ausentes neste ambiente")

    dirty_mp3 = tmp_path / "dirty_meta.mp3"
    clean_mp3 = tmp_path / "clean_out.mp3"
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:duration=2.0",
            "-metadata",
            "comment=<script>alert(1)</script>",
            "-metadata",
            "title=EvilID3",
            "-c:a",
            "libmp3lame",
            "-b:a",
            "128k",
            str(dirty_mp3),
        ],
        check=True,
    )

    clean_bytes, dur = sanitize_mp3_cdr(dirty_mp3, clean_mp3, bitrate_kbps=192)
    assert dur == pytest.approx(2.0, abs=0.2)
    assert len(clean_bytes) > 1000
    assert b"<script>" not in clean_bytes
    assert b"EvilID3" not in clean_bytes

    # Container MP4 real mascarado como .mp3 -> rejeitado pelo ffprobe CDR
    disguised_mp4 = tmp_path / "fake_mp3_is_actually_mp4.mp3"
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "testsrc=size=16x16:rate=2:duration=1",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:duration=1",
            "-f",
            "mp4",
            "-c:v",
            "mpeg4",
            "-c:a",
            "aac",
            str(disguised_mp4),
        ],
        check=True,
    )
    with pytest.raises(TikTokExtractionError) as exc_polyglot:
        sanitize_mp3_cdr(disguised_mp4, tmp_path / "should_not_exist.mp3")
    assert exc_polyglot.value.error_code in {"UNSUPPORTED_AUDIO_CONTAINER", "FORBIDDEN_VIDEO_STREAM"}
    assert not (tmp_path / "should_not_exist.mp3").exists()

    # Bytes HTML/script disfarçados -> rejeitados
    fake_html = tmp_path / "html_payload.mp3"
    fake_html.write_bytes(b"<!doctype html><script>alert(1)</script>")
    with pytest.raises(TikTokExtractionError):
        sanitize_mp3_cdr(fake_html, tmp_path / "should_not_exist2.mp3")


def test_long_tiktok_precheck_bestaudio_and_adaptive_bitrate() -> None:
    assert select_target_bitrate_kbps(None) == 256
    assert select_target_bitrate_kbps(180.0) == 256
    assert select_target_bitrate_kbps(360.0) == 256
    assert select_target_bitrate_kbps(361.0) == 192
    assert select_target_bitrate_kbps(595.0) == 192

    download_called = False

    def probe_too_long(cmd: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
        assert "--dump-single-json" in cmd
        return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps({"id": "99", "duration": 640}), stderr="")

    def fail_if_downloaded(cmd: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
        nonlocal download_called
        download_called = True
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

    with pytest.raises(TikTokExtractionError) as exc:
        extract_tiktok_audio(
            "https://www.tiktok.com/@mixtape/video/7345678909",
            max_duration_sec=600,
            runner=fail_if_downloaded,
            probe_runner=probe_too_long,
        )
    assert exc.value.error_code == "TIKTOK_DURATION_EXCEEDED"
    assert download_called is False

    seen_cmd: list[str] = []

    def probe_long_allowed(cmd: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
        return subprocess.CompletedProcess(
            cmd,
            0,
            stdout=json.dumps({"id": "77", "duration": 480.0, "track": "Long Set"}),
            stderr="",
        )

    def fake_long_download(cmd: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
        seen_cmd.extend(cmd)
        tmp_dir = Path(cmd[cmd.index("-o") + 1]).parent
        (tmp_dir / "track.mp3").write_bytes(b"ID3\x03\x00long-set-mp3")
        (tmp_dir / "track.info.json").write_text(json.dumps({"id": "77", "duration": 480.0}), encoding="utf-8")
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

    extracted = extract_tiktok_audio(
        "https://www.tiktok.com/@mixtape/video/7345678977",
        max_duration_sec=600,
        runner=fake_long_download,
        probe_runner=probe_long_allowed,
    )
    assert extracted.duration_sec == pytest.approx(480.0)
    assert "bestaudio[ext=m4a]/bestaudio/best" in seen_cmd
    assert "192K" in seen_cmd
    assert "150M" in seen_cmd
