"""Pipeline end-to-end de áudio para `EncounterChart JSON v1` no `/worker`."""

from __future__ import annotations

import logging
import time
import uuid
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any

from resonantia_worker.audio.decoder import (
    AudioDecodeConfig,
    DecodedAudio,
    decode_audio_file,
    decode_stored_audio,
    validate_sha256_hex,
)
from resonantia_worker.audio.postprocess import (
    PostProcessConfig,
    postprocess_tcn_outputs,
)
from resonantia_worker.audio.spectral import extract_spectral_features
from resonantia_worker.audio.structure import analyze_musical_structure
from resonantia_worker.chart.generator import (
    DEFAULT_MODEL_VERSION,
    TrackMetadataInput,
    generate_encounter_chart,
)
from resonantia_worker.chart.validator import canonical_chart_json
from resonantia_worker.errors import PermanentJobError, WorkerJobError
from resonantia_worker.model.tcn_loader import LoadedTCNModel
from resonantia_worker.queue.dlq import DlqErrorType
from resonantia_worker.queue.stream_consumer import StreamJob
from resonantia_worker.storage.postgres_repo import PostgresRepository
from resonantia_worker.storage.redis_store import RedisJobStore


@dataclass(frozen=True, slots=True)
class PipelineTimings:
    """Métricas de latência por etapa do pipeline (em milissegundos)."""

    decode_ms: float
    inference_ms: float
    spectral_ms: float
    postprocess_ms: float
    chart_ms: float
    persist_ms: float
    total_ms: float


@dataclass(frozen=True, slots=True)
class PipelineOutput:
    """Resultado completo gerado pelo pipeline para persistência ou export CLI."""

    chart: dict[str, Any]
    chart_json: str
    sha256: str
    timings: PipelineTimings


def _is_valid_uuid(value: str) -> bool:
    try:
        uuid.UUID(value)
        return True
    except ValueError:
        return False


def generate_chart_from_file(
    audio_input: str | Path,
    *,
    loaded_model: LoadedTCNModel,
    storage_dir: Path | None = None,
    expected_sha256: str | None = None,
    title: str = "Untitled Track",
    artist: str = "Unknown Artist",
    generated_at: datetime | str | None = None,
) -> PipelineOutput:
    """Executa decodificação, inferência TCN, DSP espectral, estrutura e síntese do chart."""
    total_start = time.perf_counter()
    metadata = loaded_model.metadata

    decode_cfg = (
        AudioDecodeConfig.from_model_metadata(metadata)
        if metadata is not None
        else AudioDecodeConfig()
    )
    pp_cfg = (
        PostProcessConfig.from_model_metadata(metadata)
        if metadata is not None
        else PostProcessConfig()
    )
    model_version = metadata.model_version if metadata is not None else DEFAULT_MODEL_VERSION

    t0 = time.perf_counter()
    decoded: DecodedAudio
    if storage_dir is not None:
        decoded = decode_stored_audio(
            audio_input,
            storage_dir,
            expected_sha256=expected_sha256,
            config=decode_cfg,
            mel_transform=loaded_model.mel_transform,
        )
    else:
        decoded = decode_audio_file(
            audio_input,
            expected_sha256=expected_sha256,
            config=decode_cfg,
            mel_transform=loaded_model.mel_transform,
        )
    decode_ms = round((time.perf_counter() - t0) * 1_000.0, 2)

    t1 = time.perf_counter()
    tcn_out = loaded_model.predict_proba(decoded.log_mel)
    inference_ms = round((time.perf_counter() - t1) * 1_000.0, 2)

    t2 = time.perf_counter()
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)
    spectral_ms = round((time.perf_counter() - t2) * 1_000.0, 2)

    t3 = time.perf_counter()
    pp_result = postprocess_tcn_outputs(
        tcn_out.probabilities,
        spectral,
        config=pp_cfg,
        duration_sec=decoded.metadata.duration_sec,
    )
    structure = analyze_musical_structure(
        pp_result,
        spectral,
        duration_sec=decoded.metadata.duration_sec,
        beat_probs=tcn_out.probabilities[0],
        downbeat_probs=tcn_out.probabilities[1],
    )
    postprocess_ms = round((time.perf_counter() - t3) * 1_000.0, 2)

    t4 = time.perf_counter()
    chart = generate_encounter_chart(
        structure,
        track=TrackMetadataInput(
            sha256=decoded.metadata.sha256,
            title=title,
            artist=artist,
            sample_rate_hz=decoded.metadata.sample_rate,
        ),
        model_version=model_version,
        generated_at=generated_at,
    )
    chart_json = canonical_chart_json(chart)
    chart_ms = round((time.perf_counter() - t4) * 1_000.0, 2)
    total_ms = round((time.perf_counter() - total_start) * 1_000.0, 2)

    return PipelineOutput(
        chart=chart,
        chart_json=chart_json,
        sha256=decoded.metadata.sha256,
        timings=PipelineTimings(
            decode_ms=decode_ms,
            inference_ms=inference_ms,
            spectral_ms=spectral_ms,
            postprocess_ms=postprocess_ms,
            chart_ms=chart_ms,
            persist_ms=0.0,
            total_ms=total_ms,
        ),
    )


class AudioAnalysisPipeline:
    """Orquestrador stateful do worker conectando áudio/TCN ao PostgreSQL e Redis."""

    def __init__(
        self,
        *,
        loaded_model: LoadedTCNModel,
        storage_dir: Path,
        postgres_repo: PostgresRepository,
        redis_store: RedisJobStore,
        worker_id: str,
        logger: logging.Logger | None = None,
    ) -> None:
        self._loaded_model = loaded_model
        self._storage_dir = storage_dir
        self._postgres_repo = postgres_repo
        self._redis_store = redis_store
        self._worker_id = worker_id
        self._logger = logger or logging.getLogger("resonantia_worker.pipeline")

    @staticmethod
    def _validate_job_payload(job: StreamJob) -> tuple[str, str, str, str, str]:
        job_id = job.payload.get("job_id", "").strip()
        if not job_id or not _is_valid_uuid(job_id):
            raise PermanentJobError(
                f"job_id ausente ou UUID inválido no Stream: {job.job_id!r}",
                error_code="INVALID_JOB_PAYLOAD",
            )

        raw_sha = job.payload.get("sha256") or job.payload.get("track_sha256") or ""
        try:
            sha256 = validate_sha256_hex(raw_sha)
        except ValueError as exc:
            raise PermanentJobError(str(exc), error_code="INVALID_SHA256") from exc

        audio_path = job.payload.get("audio_path", "").strip()
        if not audio_path:
            raise PermanentJobError(
                "Campo obrigatório 'audio_path' ausente no payload do job.",
                error_code="INVALID_JOB_PAYLOAD",
            )

        title = job.payload.get("title") or "Untitled Track"
        artist = job.payload.get("artist") or "Unknown Artist"
        return job_id, sha256, audio_path, title, artist

    def process_job(self, job: StreamJob) -> PipelineOutput:
        """Processa um `StreamJob` completo e persiste o resultado no PostgreSQL e Redis."""
        overall_start = time.perf_counter()
        job_id, sha256, audio_path, title, artist = self._validate_job_payload(job)

        self._postgres_repo.mark_job_processing(
            job_id=job_id,
            worker_id=self._worker_id,
            attempt_count=job.attempt_count,
            stream_message_id=job.message_id,
        )
        self._redis_store.publish_processing(
            job_id=job_id,
            sha256=sha256,
            worker_id=self._worker_id,
            attempt=job.attempt_count,
        )

        output = generate_chart_from_file(
            audio_path,
            loaded_model=self._loaded_model,
            storage_dir=self._storage_dir,
            expected_sha256=sha256,
            title=title,
            artist=artist,
        )

        persist_start = time.perf_counter()
        total_elapsed_ms = int(round((time.perf_counter() - overall_start) * 1_000.0))

        cache_chart_raw = job.payload.get("cache_chart", "true").strip().lower()
        cache_chart = cache_chart_raw not in ("false", "0", "no")

        self._postgres_repo.save_beatmap_and_complete_job(
            job_id=job_id,
            track_sha256=sha256,
            chart=output.chart,
            model_sha256=self._loaded_model.model_sha256,
            worker_id=self._worker_id,
            attempt_count=job.attempt_count,
            processing_ms=total_elapsed_ms,
            chart_json_text=output.chart_json,
        )
        self._redis_store.cache_chart_and_publish_completed(
            job_id=job_id,
            sha256=sha256,
            chart=output.chart,
            worker_id=self._worker_id,
            attempt=job.attempt_count,
            processing_ms=total_elapsed_ms,
            chart_json_text=output.chart_json,
            cache_chart=cache_chart,
        )
        persist_ms = round((time.perf_counter() - persist_start) * 1_000.0, 2)
        final_total_ms = round((time.perf_counter() - overall_start) * 1_000.0, 2)

        final_timings = PipelineTimings(
            decode_ms=output.timings.decode_ms,
            inference_ms=output.timings.inference_ms,
            spectral_ms=output.timings.spectral_ms,
            postprocess_ms=output.timings.postprocess_ms,
            chart_ms=output.timings.chart_ms,
            persist_ms=persist_ms,
            total_ms=final_total_ms,
        )

        self._logger.info(
            "Pipeline Audio-to-Encounter concluído com sucesso",
            extra={
                "event": "pipeline_job_completed",
                "job_id": job_id,
                "stream_id": job.message_id,
                "sha256": sha256,
                "attempt": job.attempt_count,
                "bpm": output.chart["bpm"],
                "beats_count": len(output.chart["beats"]),
                "onsets_count": len(output.chart["onsets"]),
                "sections_count": len(output.chart["sections"]),
                "events_count": len(output.chart["events"]),
                "decode_ms": final_timings.decode_ms,
                "inference_ms": final_timings.inference_ms,
                "spectral_ms": final_timings.spectral_ms,
                "postprocess_ms": final_timings.postprocess_ms,
                "chart_ms": final_timings.chart_ms,
                "persist_ms": final_timings.persist_ms,
                "total_ms": final_timings.total_ms,
            },
        )
        return PipelineOutput(
            chart=output.chart,
            chart_json=output.chart_json,
            sha256=output.sha256,
            timings=final_timings,
        )

    def handle_terminal_failure(
        self,
        job: StreamJob,
        err: WorkerJobError,
        error_type: DlqErrorType,
    ) -> None:
        """Atualiza PostgreSQL e Redis Pub/Sub quando o job falha definitivamente na DLQ."""
        if _is_valid_uuid(job.job_id):
            self._postgres_repo.mark_job_failed(
                job_id=job.job_id,
                worker_id=self._worker_id,
                attempt_count=job.attempt_count,
                error_code=err.error_code,
                error_message=f"[{error_type}] {err}",
            )

        self._redis_store.publish_failed(
            job_id=job.job_id,
            sha256=job.track_sha256,
            worker_id=self._worker_id,
            attempt=job.attempt_count,
            error_code=err.error_code,
        )
