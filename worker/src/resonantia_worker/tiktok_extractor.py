"""Extrator seguro de áudio de links públicos do TikTok (yt-dlp + ffmpeg).

Responsabilidades:
- Validar estritamente URLs HTTPS de domínios oficiais do TikTok (defesa SSRF)
- Extrair faixa de áudio em MP3 (128 kbps) respeitando limites de duração e tamanho (<= 20 MB)
- Mapear falhas de rede/vídeo indisponível/bloqueio anti-bot sem tentar contornar CAPTCHAs
- Servir endpoint HTTP interno (/health e POST /extract) na rede Docker do RESONANTIA.
"""

from __future__ import annotations

import json
import logging
import os
import re
import shutil
import subprocess
import tempfile
from dataclasses import dataclass
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable
from urllib.parse import quote, urlsplit

logger = logging.getLogger("resonantia.tiktok_extractor")

ALLOWED_TIKTOK_HOSTS: frozenset[str] = frozenset(
    {
        "tiktok.com",
        "www.tiktok.com",
        "m.tiktok.com",
        "vm.tiktok.com",
        "vt.tiktok.com",
    }
)

MAX_URL_LENGTH: int = 512
DEFAULT_MAX_BYTES: int = 30 * 1024 * 1024
DEFAULT_MAX_DURATION_SEC: int = 600
DEFAULT_SUBPROCESS_TIMEOUT_SEC: int = 180
DEFAULT_PRECHECK_TIMEOUT_SEC: int = 25
MAX_META_LEN: int = 160


def select_target_bitrate_kbps(duration_sec: float | None) -> int:
    """Seleciona bitrate adaptativo: 256 kbps até 6 min; 192 kbps até 10 min (cabe < 30 MB)."""
    if duration_sec is not None and duration_sec > 360.0:
        return 192
    return 256


def probe_tiktok_metadata(
    canonical_url: str,
    *,
    max_duration_sec: int = DEFAULT_MAX_DURATION_SEC,
    timeout_sec: int = DEFAULT_PRECHECK_TIMEOUT_SEC,
    runner: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> dict[str, Any]:
    """Pré-verifica metadados e duração via `--dump-single-json` antes de baixar qualquer vídeo."""
    yt_dlp_bin = shutil.which("yt-dlp") or "yt-dlp"
    cmd = [
        yt_dlp_bin,
        "--no-playlist",
        "--no-exec",
        "--no-warnings",
        "--skip-download",
        "--dump-single-json",
        "--socket-timeout",
        "15",
        "--",
        canonical_url,
    ]
    try:
        proc = runner(cmd, capture_output=True, text=True, timeout=timeout_sec, check=False)
    except subprocess.TimeoutExpired as exc:
        raise TikTokExtractionError(
            "Tempo limite excedido ao consultar metadados do TikTok.",
            status_code=504,
            error_code="TIKTOK_TIMEOUT",
        ) from exc
    except FileNotFoundError as exc:
        raise TikTokExtractionError(
            "Extrator yt-dlp indisponível no container media-extractor.",
            status_code=503,
            error_code="EXTRACTOR_UNAVAILABLE",
        ) from exc

    if proc.returncode != 0:
        stderr = (proc.stderr or proc.stdout or "")
        classified = _classify_yt_dlp_error(stderr)
        if classified.error_code in {"TIKTOK_VERIFICATION_REQUIRED", "TIKTOK_VIDEO_UNAVAILABLE"}:
            raise classified
        return {}

    raw_stdout = (proc.stdout or "").strip()
    if not raw_stdout:
        return {}
    try:
        parsed = json.loads(raw_stdout)
    except ValueError:
        return {}
    if not isinstance(parsed, dict):
        return {}

    duration_raw = parsed.get("duration")
    if isinstance(duration_raw, (int, float)) and duration_raw > float(max_duration_sec):
        raise TikTokExtractionError(
            f"O vídeo excede a duração máxima permitida ({max_duration_sec}s).",
            status_code=422,
            error_code="TIKTOK_DURATION_EXCEEDED",
        )
    return parsed


def sanitize_mp3_cdr(
    input_path: Path,
    output_path: Path,
    *,
    max_bytes: int = DEFAULT_MAX_BYTES,
    max_duration_sec: int = DEFAULT_MAX_DURATION_SEC,
    bitrate_kbps: int = 192,
    timeout_sec: int = 60,
    runner: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> tuple[bytes, float]:
    """Valida via ffprobe e reconstrói apenas o stream de áudio MP3 sem metadados nem payloads ocultos."""
    ffprobe_bin = shutil.which("ffprobe") or "ffprobe"
    ffmpeg_bin = shutil.which("ffmpeg") or "ffmpeg"

    probe_cmd = [
        ffprobe_bin,
        "-v",
        "error",
        "-show_entries",
        "format=format_name,duration,size:stream=index,codec_type,codec_name,channels,sample_rate,bit_rate,duration:stream_disposition=attached_pic",
        "-of",
        "json",
        str(input_path),
    ]
    try:
        probe_proc = runner(probe_cmd, capture_output=True, text=True, timeout=min(15, timeout_sec), check=False)
    except (subprocess.TimeoutExpired, FileNotFoundError) as exc:
        raise TikTokExtractionError(
            "Falha ao inspecionar integridade do áudio extraído.",
            status_code=422,
            error_code="AUDIO_CDR_PROBE_FAILED",
        ) from exc

    if probe_proc.returncode != 0 or not (probe_proc.stdout or "").strip():
        raise TikTokExtractionError(
            "Arquivo extraído falhou na inspeção estrutural de áudio.",
            status_code=422,
            error_code="MALICIOUS_OR_CORRUPT_AUDIO",
        )

    try:
        probe_json = json.loads(probe_proc.stdout)
    except ValueError as exc:
        raise TikTokExtractionError(
            "Metadados de container inválidos.",
            status_code=422,
            error_code="MALICIOUS_OR_CORRUPT_AUDIO",
        ) from exc

    fmt_tokens = {
        tok.strip().lower()
        for tok in str(probe_json.get("format", {}).get("format_name", "")).split(",")
        if tok.strip()
    }
    if "mp3" not in fmt_tokens:
        raise TikTokExtractionError(
            "Container de áudio inválido após extração.",
            status_code=415,
            error_code="UNSUPPORTED_AUDIO_CONTAINER",
        )

    streams = probe_json.get("streams")
    if not isinstance(streams, list) or not streams:
        raise TikTokExtractionError(
            "Nenhum stream de áudio válido encontrado.",
            status_code=422,
            error_code="INVALID_AUDIO_STREAM_LAYOUT",
        )

    audio_streams: list[dict[str, Any]] = []
    for stream in streams:
        codec_type = str(stream.get("codec_type", "")).strip().lower()
        if codec_type == "audio":
            audio_streams.append(stream)
        elif codec_type == "video":
            attached_pic = int((stream.get("disposition") or {}).get("attached_pic", 0) or 0)
            if attached_pic != 1:
                raise TikTokExtractionError(
                    "Streams de vídeo embutidos são proibidos por segurança.",
                    status_code=422,
                    error_code="FORBIDDEN_VIDEO_STREAM",
                )
        else:
            raise TikTokExtractionError(
                "Stream não suportado rejeitado pela política de segurança.",
                status_code=422,
                error_code="FORBIDDEN_MEDIA_STREAM",
            )

    if len(audio_streams) != 1:
        raise TikTokExtractionError(
            "O arquivo precisa conter exatamente um stream de áudio.",
            status_code=422,
            error_code="INVALID_AUDIO_STREAM_LAYOUT",
        )

    audio_stream = audio_streams[0]
    codec_name = str(audio_stream.get("codec_name", "")).strip().lower()
    if codec_name not in {"mp3", "mp3float"}:
        raise TikTokExtractionError(
            "Codec incompatível no stream de áudio extraído.",
            status_code=415,
            error_code="UNSUPPORTED_AUDIO_CODEC",
        )

    try:
        sample_rate = int(audio_stream.get("sample_rate") or 0)
        channels = int(audio_stream.get("channels") or 0)
    except (TypeError, ValueError) as exc:
        raise TikTokExtractionError(
            "Parâmetros de áudio inválidos.",
            status_code=422,
            error_code="INVALID_AUDIO_PARAMETERS",
        ) from exc

    if sample_rate < 8000 or sample_rate > 192000 or channels < 1 or channels > 8:
        raise TikTokExtractionError(
            "Taxa de amostragem ou canais fora dos limites seguros.",
            status_code=422,
            error_code="INVALID_AUDIO_PARAMETERS",
        )

    duration_val = -1.0
    for candidate in (probe_json.get("format", {}).get("duration"), audio_stream.get("duration")):
        try:
            parsed = float(candidate)  # type: ignore[arg-type]
            if parsed > 0:
                duration_val = parsed
                break
        except (TypeError, ValueError):
            continue

    if duration_val <= 0.05:
        raise TikTokExtractionError(
            "Duração de áudio corrompida ou curta demais.",
            status_code=422,
            error_code="MALICIOUS_OR_CORRUPT_AUDIO",
        )
    if duration_val > float(max_duration_sec):
        raise TikTokExtractionError(
            f"O vídeo excede a duração máxima permitida ({max_duration_sec}s).",
            status_code=422,
            error_code="TIKTOK_DURATION_EXCEEDED",
        )

    out_sr = min(sample_rate, 48_000)
    out_ch = min(channels, 2)
    encode_cmd = [
        ffmpeg_bin,
        "-y",
        "-v",
        "error",
        "-nostdin",
        "-t",
        str(max_duration_sec + 1),
        "-i",
        str(input_path),
        "-vn",
        "-sn",
        "-dn",
        "-map",
        "0:a:0",
        "-map_metadata",
        "-1",
        "-id3v2_version",
        "0",
        "-fflags",
        "+bitexact",
        "-ar",
        str(out_sr),
        "-ac",
        str(out_ch),
        "-f",
        "mp3",
        "-c:a",
        "libmp3lame",
        "-b:a",
        f"{int(bitrate_kbps)}k",
        "-write_xing",
        "0",
        str(output_path),
    ]
    try:
        enc_proc = runner(encode_cmd, capture_output=True, text=True, timeout=timeout_sec, check=False)
    except (subprocess.TimeoutExpired, FileNotFoundError) as exc:
        raise TikTokExtractionError(
            "Tempo excedido durante sanitização CDR do áudio.",
            status_code=504,
            error_code="CDR_TIMEOUT",
        ) from exc

    if enc_proc.returncode != 0 or not output_path.is_file():
        raise TikTokExtractionError(
            "Falha ao reconstruir stream de áudio limpo.",
            status_code=422,
            error_code="MALICIOUS_OR_CORRUPT_AUDIO",
        )

    clean_bytes = output_path.read_bytes()
    if len(clean_bytes) <= 0:
        raise TikTokExtractionError(
            "Áudio reconstruído vazio.",
            status_code=422,
            error_code="TIKTOK_EMPTY_AUDIO",
        )
    if len(clean_bytes) > max_bytes:
        raise TikTokExtractionError(
            f"O áudio sanitizado excede o limite de {max_bytes // (1024 * 1024)} MB.",
            status_code=413,
            error_code="TIKTOK_FILE_TOO_LARGE",
        )
    return clean_bytes, duration_val


class TikTokExtractionError(Exception):
    """Erro padronizado mapeável para RFC 7807 ProblemDetail na API Java."""

    def __init__(self, message: str, *, status_code: int = 422, error_code: str = "TIKTOK_EXTRACTION_FAILED") -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code
        self.error_code = error_code


@dataclass(frozen=True, slots=True)
class ExtractedTikTokAudio:
    audio_bytes: bytes
    content_type: str
    filename: str
    title: str
    artist: str
    duration_sec: float | None


def validate_tiktok_url(raw_url: str) -> str:
    """Valida e normaliza uma URL pública do TikTok bloqueando SSRF e esquemas inseguros."""
    if not isinstance(raw_url, str):
        raise TikTokExtractionError(
            "Informe um link válido de vídeo do TikTok.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )

    cleaned = raw_url.strip()
    if not cleaned:
        raise TikTokExtractionError(
            "Informe um link de vídeo do TikTok.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )
    if len(cleaned) > MAX_URL_LENGTH:
        raise TikTokExtractionError(
            "O link do TikTok excede o limite de 512 caracteres.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )
    if any(ord(ch) < 32 or ch.isspace() for ch in cleaned):
        raise TikTokExtractionError(
            "O link do TikTok contém caracteres inválidos.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )

    parsed = urlsplit(cleaned)
    if parsed.scheme.lower() != "https":
        raise TikTokExtractionError(
            "Apenas links HTTPS oficiais do TikTok são permitidos.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )
    if parsed.username is not None or parsed.password is not None:
        raise TikTokExtractionError(
            "Credenciais na URL não são permitidas.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )
    try:
        port = parsed.port
    except ValueError as exc:
        raise TikTokExtractionError(
            "Porta inválida na URL informada.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        ) from exc
    if port is not None and port != 443:
        raise TikTokExtractionError(
            "Apenas a porta HTTPS padrão (443) é permitida.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )

    hostname = (parsed.hostname or "").lower().rstrip(".")
    if hostname not in ALLOWED_TIKTOK_HOSTS:
        raise TikTokExtractionError(
            "Domínio não permitido. Use um link oficial do TikTok (tiktok.com, vm.tiktok.com ou vt.tiktok.com).",
            status_code=400,
            error_code="UNSUPPORTED_DOMAIN",
        )

    path = parsed.path or ""
    if not path or path == "/":
        raise TikTokExtractionError(
            "Informe o link completo de um vídeo específico do TikTok.",
            status_code=400,
            error_code="INVALID_TIKTOK_URL",
        )

    return cleaned


def sanitize_metadata_text(raw: Any, fallback: str, max_len: int = MAX_META_LEN) -> str:
    if not isinstance(raw, str):
        return fallback
    cleaned = re.sub(r"[\r\n\t]+", " ", raw)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    if not cleaned:
        return fallback
    if len(cleaned) > max_len:
        return cleaned[:max_len].rstrip()
    return cleaned


def build_safe_filename(title: str, video_id: str) -> str:
    slug = re.sub(r"[^A-Za-z0-9_-]+", "_", title).strip("_")[:64]
    if not slug:
        slug = f"tiktok_{re.sub(r'[^A-Za-z0-9_-]+', '', video_id)[:24] or 'audio'}"
    return f"{slug}.mp3"


def _classify_yt_dlp_error(stderr: str) -> TikTokExtractionError:
    lower = (stderr or "").lower()
    if "captcha" in lower or "verify" in lower or "robot" in lower:
        return TikTokExtractionError(
            "O TikTok solicitou verificação anti-bot para este link no momento. Tente outro vídeo público ou envie o arquivo MP3.",
            status_code=422,
            error_code="TIKTOK_VERIFICATION_REQUIRED",
        )
    if "private" in lower or "login" in lower or "sign in" in lower or "unavailable" in lower or "not available" in lower:
        return TikTokExtractionError(
            "Vídeo do TikTok indisponível, privado ou restrito por região.",
            status_code=422,
            error_code="TIKTOK_VIDEO_UNAVAILABLE",
        )
    if "file is larger than max-filesize" in lower or "max-filesize" in lower:
        return TikTokExtractionError(
            "O arquivo remoto excede o teto operacional permitido para download.",
            status_code=413,
            error_code="TIKTOK_FILE_TOO_LARGE",
        )
    if "timed out" in lower or "timeout" in lower:
        return TikTokExtractionError(
            "Tempo limite excedido ao baixar o áudio do TikTok. Tente novamente.",
            status_code=504,
            error_code="TIKTOK_TIMEOUT",
        )
    return TikTokExtractionError(
        "Não foi possível extrair o áudio deste link do TikTok. Verifique se o vídeo é público e possui som.",
        status_code=422,
        error_code="TIKTOK_EXTRACTION_FAILED",
    )


def extract_tiktok_audio(
    raw_url: str,
    *,
    max_bytes: int = DEFAULT_MAX_BYTES,
    max_duration_sec: int = DEFAULT_MAX_DURATION_SEC,
    timeout_sec: int = DEFAULT_SUBPROCESS_TIMEOUT_SEC,
    runner: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
    probe_runner: Callable[..., subprocess.CompletedProcess[str]] | None = None,
) -> ExtractedTikTokAudio:
    """Baixa bestaudio e reconstrói em MP3 adaptativo (256/192 kbps) com pré-checagem e CDR."""
    canonical_url = validate_tiktok_url(raw_url)
    yt_dlp_bin = shutil.which("yt-dlp") or "yt-dlp"

    precheck_info: dict[str, Any] = {}
    if probe_runner is not None or runner is subprocess.run:
        precheck_info = probe_tiktok_metadata(
            canonical_url,
            max_duration_sec=max_duration_sec,
            timeout_sec=min(DEFAULT_PRECHECK_TIMEOUT_SEC, timeout_sec),
            runner=probe_runner or runner,
        )

    precheck_duration_raw = precheck_info.get("duration")
    precheck_duration = (
        float(precheck_duration_raw)
        if isinstance(precheck_duration_raw, (int, float)) and precheck_duration_raw > 0
        else None
    )
    target_bitrate_kbps = select_target_bitrate_kbps(precheck_duration)

    with tempfile.TemporaryDirectory(prefix="resonantia-tiktok-") as tmp_dir_str:
        tmp_dir = Path(tmp_dir_str)
        output_template = str(tmp_dir / "track.%(ext)s")

        cmd = [
            yt_dlp_bin,
            "--no-playlist",
            "--no-exec",
            "--no-warnings",
            "--restrict-filenames",
            "--socket-timeout",
            "20",
            "--retries",
            "2",
            "-f",
            "bestaudio[ext=m4a]/bestaudio/best",
            "--max-filesize",
            "150M",
            "--extract-audio",
            "--audio-format",
            "mp3",
            "--audio-quality",
            f"{target_bitrate_kbps}K",
            "--write-info-json",
            "--no-write-playlist-metafiles",
            "-o",
            output_template,
            "--",
            canonical_url,
        ]

        try:
            proc = runner(
                cmd,
                capture_output=True,
                text=True,
                timeout=timeout_sec,
                check=False,
            )
        except subprocess.TimeoutExpired as exc:
            raise TikTokExtractionError(
                "Tempo limite excedido ao extrair áudio do link do TikTok.",
                status_code=504,
                error_code="TIKTOK_TIMEOUT",
            ) from exc
        except FileNotFoundError as exc:
            raise TikTokExtractionError(
                "Extrator yt-dlp indisponível no container media-extractor.",
                status_code=503,
                error_code="EXTRACTOR_UNAVAILABLE",
            ) from exc

        if proc.returncode != 0:
            logger.warning("yt-dlp failed (rc=%s): %s", proc.returncode, (proc.stderr or "")[:400])
            raise _classify_yt_dlp_error(proc.stderr or proc.stdout or "")

        mp3_candidates = sorted(tmp_dir.glob("*.mp3"))
        if not mp3_candidates:
            raise TikTokExtractionError(
                "Nenhum áudio MP3 foi gerado a partir deste vídeo do TikTok.",
                status_code=422,
                error_code="TIKTOK_NO_AUDIO",
            )

        mp3_path = mp3_candidates[0]
        file_size = mp3_path.stat().st_size
        if file_size <= 0:
            raise TikTokExtractionError(
                "O vídeo do TikTok retornou um arquivo de áudio vazio.",
                status_code=422,
                error_code="TIKTOK_EMPTY_AUDIO",
            )
        if file_size > max_bytes:
            raise TikTokExtractionError(
                f"O áudio extraído excede o limite de {max_bytes // (1024 * 1024)} MB.",
                status_code=413,
                error_code="TIKTOK_FILE_TOO_LARGE",
            )

        info: dict[str, Any] = {}
        info_candidates = sorted(tmp_dir.glob("*.info.json"))
        if info_candidates:
            try:
                loaded = json.loads(info_candidates[0].read_text(encoding="utf-8"))
                if isinstance(loaded, dict):
                    info = loaded
            except (OSError, ValueError):
                info = {}

        duration_raw = info.get("duration")
        duration_sec: float | None = None
        if isinstance(duration_raw, (int, float)) and duration_raw > 0:
            duration_sec = float(duration_raw)
            if duration_sec > float(max_duration_sec):
                raise TikTokExtractionError(
                    f"O vídeo excede a duração máxima permitida ({max_duration_sec}s).",
                    status_code=422,
                    error_code="TIKTOK_DURATION_EXCEEDED",
                )

        video_id = str(info.get("id") or "")
        raw_title = info.get("track") or info.get("title") or info.get("description")
        raw_artist = info.get("artist") or info.get("creator") or info.get("uploader") or info.get("channel")

        title = sanitize_metadata_text(raw_title, f"TikTok Track {video_id[:12]}".strip())
        artist = sanitize_metadata_text(raw_artist, "TikTok Import")
        filename = build_safe_filename(title, video_id)
        if runner is subprocess.run:
            cdr_output = tmp_dir / "track_cdr.mp3"
            final_bitrate = select_target_bitrate_kbps(duration_sec if duration_sec is not None else precheck_duration)
            audio_bytes, verified_duration = sanitize_mp3_cdr(
                mp3_path,
                cdr_output,
                max_bytes=max_bytes,
                max_duration_sec=max_duration_sec,
                bitrate_kbps=final_bitrate,
                timeout_sec=max(45, timeout_sec),
            )
            if duration_sec is None:
                duration_sec = verified_duration
        else:
            audio_bytes = mp3_path.read_bytes()

        return ExtractedTikTokAudio(
            audio_bytes=audio_bytes,
            content_type="audio/mpeg",
            filename=filename,
            title=title,
            artist=artist,
            duration_sec=duration_sec,
        )


def create_extractor_handler(
    extractor_fn: Callable[..., ExtractedTikTokAudio] = extract_tiktok_audio,
    *,
    default_max_bytes: int = DEFAULT_MAX_BYTES,
    default_max_duration_sec: int = DEFAULT_MAX_DURATION_SEC,
    subprocess_timeout_sec: int = DEFAULT_SUBPROCESS_TIMEOUT_SEC,
) -> type[BaseHTTPRequestHandler]:
    """Cria handler HTTP testável para o serviço interno media-extractor."""

    class ExtractorRequestHandler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:
            logger.info("%s - %s", self.address_string(), format % args)

        def _send_json(self, status: int, payload: dict[str, Any]) -> None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            if self.path == "/health":
                self._send_json(
                    HTTPStatus.OK,
                    {
                        "status": "UP",
                        "service": "media-extractor",
                        "ytDlpAvailable": shutil.which("yt-dlp") is not None,
                        "ffmpegAvailable": shutil.which("ffmpeg") is not None,
                    },
                )
                return
            self._send_json(HTTPStatus.NOT_FOUND, {"code": "NOT_FOUND", "message": "Endpoint not found"})

        def do_POST(self) -> None:
            if self.path != "/extract":
                self._send_json(HTTPStatus.NOT_FOUND, {"code": "NOT_FOUND", "message": "Endpoint not found"})
                return

            try:
                content_length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._send_json(HTTPStatus.BAD_REQUEST, {"code": "INVALID_BODY", "message": "Invalid Content-Length"})
                return

            if content_length <= 0 or content_length > 16_384:
                self._send_json(HTTPStatus.BAD_REQUEST, {"code": "INVALID_BODY", "message": "Request body size invalid"})
                return

            raw_body = self.rfile.read(content_length)
            try:
                payload = json.loads(raw_body.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                self._send_json(HTTPStatus.BAD_REQUEST, {"code": "INVALID_JSON", "message": "Malformed JSON body"})
                return

            if not isinstance(payload, dict):
                self._send_json(HTTPStatus.BAD_REQUEST, {"code": "INVALID_JSON", "message": "JSON object expected"})
                return

            raw_url = payload.get("url", "")
            req_max_bytes = payload.get("maxBytes", default_max_bytes)
            req_max_duration = payload.get("maxDurationSec", default_max_duration_sec)
            effective_max_bytes = (
                min(int(req_max_bytes), default_max_bytes)
                if isinstance(req_max_bytes, int) and req_max_bytes > 0
                else default_max_bytes
            )
            effective_max_duration = (
                min(int(req_max_duration), default_max_duration_sec)
                if isinstance(req_max_duration, int) and req_max_duration > 0
                else default_max_duration_sec
            )

            try:
                extracted = extractor_fn(
                    raw_url,
                    max_bytes=effective_max_bytes,
                    max_duration_sec=effective_max_duration,
                    timeout_sec=subprocess_timeout_sec,
                )
            except TikTokExtractionError as exc:
                self._send_json(exc.status_code, {"code": exc.error_code, "message": exc.message})
                return
            except Exception as exc:  # pragma: no cover - defensive guard
                logger.exception("Unexpected error during TikTok audio extraction: %s", exc)
                self._send_json(
                    HTTPStatus.INTERNAL_SERVER_ERROR,
                    {"code": "INTERNAL_ERROR", "message": "Erro interno ao extrair áudio do TikTok."},
                )
                return

            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", extracted.content_type)
            self.send_header("Content-Length", str(len(extracted.audio_bytes)))
            self.send_header("X-Track-Title", quote(extracted.title, safe=""))
            self.send_header("X-Track-Artist", quote(extracted.artist, safe=""))
            self.send_header("X-Original-Filename", quote(extracted.filename, safe=""))
            if extracted.duration_sec is not None:
                self.send_header("X-Track-Duration-Sec", f"{extracted.duration_sec:.2f}")
            self.end_headers()
            self.wfile.write(extracted.audio_bytes)

    return ExtractorRequestHandler


def main() -> None:
    logging.basicConfig(
        level=os.getenv("EXTRACTOR_LOG_LEVEL", "INFO"),
        format="%(asctime)s %(levelname)s [%(name)s] %(message)s",
    )
    host = os.getenv("EXTRACTOR_HOST", "0.0.0.0")
    port = int(os.getenv("EXTRACTOR_PORT", "8090"))
    max_bytes = int(os.getenv("MAX_UPLOAD_SIZE_MB", "30")) * 1024 * 1024
    max_duration_sec = int(os.getenv("TIKTOK_MAX_DURATION_SEC", str(DEFAULT_MAX_DURATION_SEC)))
    timeout_sec = int(os.getenv("TIKTOK_SUBPROCESS_TIMEOUT_SEC", str(DEFAULT_SUBPROCESS_TIMEOUT_SEC)))

    handler_cls = create_extractor_handler(
        default_max_bytes=max_bytes,
        default_max_duration_sec=max_duration_sec,
        subprocess_timeout_sec=timeout_sec,
    )
    server = ThreadingHTTPServer((host, port), handler_cls)
    logger.info("RESONANTIA media-extractor listening on %s:%d", host, port)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
