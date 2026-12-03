"""Ponto de entrada principal do worker Python/PyTorch do RESONANTIA."""

from __future__ import annotations

import argparse
import logging
import signal
import sys
import threading
from collections.abc import Sequence
from types import FrameType

import redis

from resonantia_worker.config import WorkerConfig
from resonantia_worker.logging_utils import configure_logging
from resonantia_worker.model.runtime import (
    SmokeInferenceResult,
    configure_torch_cpu,
    run_smoke_inference,
)
from resonantia_worker.queue.stream_consumer import RedisStreamConsumer, StreamJob


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    """Interpreta argumentos de linha de comando do worker."""
    parser = argparse.ArgumentParser(
        prog="resonantia_worker",
        description="Worker de análise musical em PyTorch CPU do RESONANTIA",
    )
    parser.add_argument(
        "--once",
        action="store_true",
        help="Executa apenas uma tentativa de leitura/processamento no Redis Stream e encerra.",
    )
    return parser.parse_args(argv)


def create_redis_client(config: WorkerConfig) -> redis.Redis:
    """Cria cliente Redis configurado com timeout compatível com o bloqueio de XREADGROUP."""
    socket_timeout = (config.block_ms / 1_000.0) + 5.0
    return redis.Redis(
        host=config.redis_host,
        port=config.redis_port,
        decode_responses=True,
        socket_connect_timeout=5.0,
        socket_timeout=socket_timeout,
    )


def handle_skeleton_job(job: StreamJob, logger: logging.Logger) -> SmokeInferenceResult:
    """Handler esqueleto da Sprint 1: executa inferência smoke determinística em PyTorch CPU.

    Na Sprint 3, será substituído pelo pipeline completo de decodificação de áudio,
    inferência da TCN treinada, geração do EncounterChart JSON v1 e persistência no PostgreSQL.
    """
    result = run_smoke_inference(job.track_sha256)
    logger.info(
        "Inferência smoke PyTorch CPU concluída",
        extra={
            "event": "skeleton_inference_completed",
            "job_id": job.job_id,
            "stream_id": job.message_id,
            "sha256": job.track_sha256,
            "seed": result.seed,
            "mel_bins": result.mel_bins,
            "frames": result.frames,
            "mean_energy": result.mean_energy,
            "fingerprint": result.fingerprint,
        },
    )
    return result


def run_worker(config: WorkerConfig, *, once: bool = False) -> int:
    """Inicializa runtime PyTorch CPU, conecta ao Redis Stream e inicia o consumo."""
    logger = configure_logging(config.log_level, config.worker_id)
    runtime_info = configure_torch_cpu(config.torch_num_threads)

    logger.info(
        "Worker RESONANTIA inicializado",
        extra={
            "event": "worker_starting",
            "torch_version": runtime_info.torch_version,
            "torchaudio_version": runtime_info.torchaudio_version,
            "device": runtime_info.device,
            "cuda_available": runtime_info.cuda_available,
            "num_threads": runtime_info.num_threads,
            "stream_key": config.redis_stream_key,
            "consumer_group": config.redis_consumer_group,
            "model_path": config.model_path,
        },
    )

    stop_event = threading.Event()

    def _request_shutdown(signum: int, _frame: FrameType | None) -> None:
        logger.info(
            "Sinal de encerramento recebido; finalizando loop",
            extra={"event": "worker_shutdown_signal", "signal": signum},
        )
        stop_event.set()

    signal.signal(signal.SIGINT, _request_shutdown)
    signal.signal(signal.SIGTERM, _request_shutdown)

    redis_client = create_redis_client(config)
    consumer = RedisStreamConsumer(
        redis_client,
        stream_key=config.redis_stream_key,
        consumer_group=config.redis_consumer_group,
        worker_id=config.worker_id,
        block_ms=config.block_ms,
        logger=logger,
    )

    try:
        consumer.ping()
        consumer.ensure_consumer_group()

        config.ready_file.parent.mkdir(parents=True, exist_ok=True)
        config.ready_file.touch()
        logger.info(
            "Worker pronto para consumir mensagens",
            extra={"event": "worker_ready", "ready_file": str(config.ready_file)},
        )

        def _job_handler(job: StreamJob) -> None:
            handle_skeleton_job(job, logger)

        if once:
            consumer.process_once(_job_handler)
        else:
            consumer.run_forever(_job_handler, stop_event)
    finally:
        config.ready_file.unlink(missing_ok=True)
        redis_client.close()
        logger.info("Worker encerrado", extra={"event": "worker_stopped"})

    return 0


def main(argv: Sequence[str] | None = None) -> int:
    """Entrypoint CLI do worker."""
    args = parse_args(argv)
    config = WorkerConfig.from_env()
    return run_worker(config, once=bool(args.once))


if __name__ == "__main__":
    sys.exit(main())
