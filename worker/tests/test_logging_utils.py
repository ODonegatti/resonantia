"""Testes unitários para o formatter JSON estruturado."""

from __future__ import annotations

import io
import json

from resonantia_worker.logging_utils import configure_logging


def test_structured_log_contains_worker_id_and_nullable_job_id() -> None:
    buffer = io.StringIO()
    logger = configure_logging("INFO", "worker-test-1", stream=buffer)

    logger.info("Worker iniciado", extra={"event": "worker_starting"})
    record = json.loads(buffer.getvalue().strip())

    assert record["level"] == "INFO"
    assert record["logger"] == "resonantia_worker"
    assert record["worker_id"] == "worker-test-1"
    assert record["job_id"] is None
    assert record["message"] == "Worker iniciado"
    assert record["event"] == "worker_starting"
    assert record["timestamp"].endswith("Z")


def test_structured_log_includes_explicit_job_id_and_extra_fields() -> None:
    buffer = io.StringIO()
    logger = configure_logging("INFO", "worker-test-2", stream=buffer)

    logger.info(
        "Job concluído",
        extra={
            "job_id": "job-42",
            "stream_id": "1733250000000-0",
            "duration_ms": 12.5,
        },
    )
    record = json.loads(buffer.getvalue().strip())

    assert record["worker_id"] == "worker-test-2"
    assert record["job_id"] == "job-42"
    assert record["stream_id"] == "1733250000000-0"
    assert record["duration_ms"] == 12.5
