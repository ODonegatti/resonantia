"""Ponto de entrada principal e CLI offline do worker Python/PyTorch do RESONANTIA."""

from __future__ import annotations

import argparse
import json
import signal
import sys
import threading
from collections.abc import Sequence
from pathlib import Path
from types import FrameType

import redis

from resonantia_worker.config import WorkerConfig
from resonantia_worker.logging_utils import configure_logging
from resonantia_worker.model.runtime import configure_torch_cpu
from resonantia_worker.model.tcn_loader import load_tcn_model
from resonantia_worker.pipeline import AudioAnalysisPipeline, generate_chart_from_file
from resonantia_worker.queue.dlq import DeadLetterPublisher
from resonantia_worker.queue.stream_consumer import RedisStreamConsumer
from resonantia_worker.storage.postgres_repo import PostgresRepository
from resonantia_worker.storage.redis_store import RedisJobStore


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    """Interpreta argumentos de linha de comando do worker e subcomando `generate-chart`."""
    parser = argparse.ArgumentParser(
        prog="resonantia_worker",
        description="Worker de análise musical em PyTorch CPU e gerador CLI do RESONANTIA",
    )
    parser.add_argument(
        "--once",
        action="store_true",
        help="Executa apenas uma tentativa de leitura/processamento no Redis Stream e encerra.",
    )
    subparsers = parser.add_subparsers(dest="command")

    gen_parser = subparsers.add_parser(
        "generate-chart",
        help="Executa análise offline de um arquivo MP3/WAV/OGG e grava EncounterChart JSON v1.",
    )
    gen_parser.add_argument(
        "input",
        help="Caminho do arquivo de áudio de entrada (MP3, WAV ou OGG).",
    )
    gen_parser.add_argument(
        "--output",
        required=True,
        help="Caminho do arquivo .chart.json de saída.",
    )
    gen_parser.add_argument(
        "--title",
        default="Untitled Track",
        help="Título da faixa gravado no bloco `track.title`.",
    )
    gen_parser.add_argument(
        "--artist",
        default="Unknown Artist",
        help="Artista da faixa gravado no bloco `track.artist`.",
    )
    gen_parser.add_argument(
        "--model",
        default=None,
        help="Caminho opcional do modelo TorchScript (.pt). Padrão: WORKER_MODEL_PATH.",
    )
    gen_parser.add_argument(
        "--generated-at",
        default=None,
        help="Timestamp ISO-8601 UTC opcional para geração 100%% reprodutível.",
    )
    gen_parser.add_argument(
        "--pretty",
        action="store_true",
        help="Formata o JSON de saída com indentação legível.",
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


def run_generate_chart_cli(args: argparse.Namespace, config: WorkerConfig) -> int:
    """Executa subcomando offline `generate-chart` sem depender de Redis ou PostgreSQL."""
    configure_torch_cpu(config.torch_num_threads)
    model_path = Path(args.model) if args.model else Path(config.model_path)
    loaded_model = load_tcn_model(model_path, verify_sha256=True)

    output = generate_chart_from_file(
        Path(args.input),
        loaded_model=loaded_model,
        storage_dir=None,
        expected_sha256=None,
        title=str(args.title),
        artist=str(args.artist),
        generated_at=args.generated_at,
    )

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    if args.pretty:
        rendered = json.dumps(output.chart, ensure_ascii=False, indent=2) + "\n"
    else:
        rendered = output.chart_json + "\n"
    out_path.write_text(rendered, encoding="utf-8")
    return 0


def run_worker(config: WorkerConfig, *, once: bool = False) -> int:
    """Carrega modelo TCN, conecta ao PostgreSQL/Redis Stream e inicia o loop de consumo."""
    logger = configure_logging(config.log_level, config.worker_id)
    runtime_info = configure_torch_cpu(config.torch_num_threads)

    loaded_model = load_tcn_model(config.model_path, verify_sha256=True)
    model_version = (
        loaded_model.metadata.model_version if loaded_model.metadata is not None else "unknown"
    )

    logger.info(
        "Worker RESONANTIA inicializado com modelo TorchScript carregado",
        extra={
            "event": "worker_starting",
            "torch_version": runtime_info.torch_version,
            "torchaudio_version": runtime_info.torchaudio_version,
            "device": runtime_info.device,
            "cuda_available": runtime_info.cuda_available,
            "num_threads": runtime_info.num_threads,
            "model_path": config.model_path,
            "model_version": model_version,
            "model_sha256": loaded_model.model_sha256,
            "stream_key": config.redis_stream_key,
            "consumer_group": config.redis_consumer_group,
            "dlq_key": config.redis_dlq_key,
            "audio_storage_dir": str(config.audio_storage_dir),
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
    postgres_repo = PostgresRepository(config.postgres_conninfo, logger=logger)
    redis_store = RedisJobStore(
        redis_client,
        chart_cache_ttl_sec=config.chart_cache_ttl_sec,
    )
    dlq_publisher = DeadLetterPublisher(redis_client, dlq_key=config.redis_dlq_key)
    pipeline = AudioAnalysisPipeline(
        loaded_model=loaded_model,
        storage_dir=config.audio_storage_dir,
        postgres_repo=postgres_repo,
        redis_store=redis_store,
        worker_id=config.worker_id,
        logger=logger,
    )
    consumer = RedisStreamConsumer(
        redis_client,
        stream_key=config.redis_stream_key,
        consumer_group=config.redis_consumer_group,
        worker_id=config.worker_id,
        block_ms=config.block_ms,
        claim_min_idle_ms=config.claim_min_idle_ms,
        max_retries=config.max_retries,
        dlq_publisher=dlq_publisher,
        on_terminal_failure=pipeline.handle_terminal_failure,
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

        if once:
            consumer.process_once(lambda job: pipeline.process_job(job))
        else:
            consumer.run_forever(lambda job: pipeline.process_job(job), stop_event)
    finally:
        config.ready_file.unlink(missing_ok=True)
        redis_client.close()
        logger.info("Worker encerrado", extra={"event": "worker_stopped"})

    return 0


def main(argv: Sequence[str] | None = None) -> int:
    """Entrypoint CLI do worker."""
    args = parse_args(argv)
    config = WorkerConfig.from_env()
    if args.command == "generate-chart":
        return run_generate_chart_cli(args, config)
    return run_worker(config, once=bool(args.once))


if __name__ == "__main__":
    sys.exit(main())
