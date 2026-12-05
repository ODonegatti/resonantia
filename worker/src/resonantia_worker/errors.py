"""Hierarquia explícita e classificação de erros para resiliência de fila no `/worker`."""

from __future__ import annotations

import psycopg
from redis.exceptions import RedisError

from resonantia_worker.audio.decoder import AudioDecodeError
from resonantia_worker.chart.validator import ChartValidationError


class WorkerJobError(Exception):
    """Erro base de processamento de job com código estruturado para PG/Redis/DLQ."""

    def __init__(self, message: str, *, error_code: str) -> None:
        super().__init__(message)
        self.error_code = error_code


class PermanentJobError(WorkerJobError):
    """Erro não recuperável: envia imediatamente à DLQ e confirma com `XACK`."""


class TransientJobError(WorkerJobError):
    """Erro transitório recuperável: retém no PEL para retry via `XAUTOCLAIM`."""


def classify_exception(exc: Exception) -> WorkerJobError:
    """Classifica qualquer exceção do pipeline em `PermanentJobError` ou `TransientJobError`."""
    if isinstance(exc, (PermanentJobError, TransientJobError)):
        return exc

    if isinstance(exc, AudioDecodeError):
        return PermanentJobError(str(exc), error_code=exc.error_code)

    if isinstance(exc, ChartValidationError):
        return PermanentJobError(str(exc), error_code=exc.error_code)

    if isinstance(exc, (KeyError, ValueError)):
        return PermanentJobError(str(exc), error_code="INVALID_JOB_PAYLOAD")

    if isinstance(exc, (psycopg.DataError, psycopg.IntegrityError)):
        return PermanentJobError(str(exc), error_code="POSTGRES_CONSTRAINT_ERROR")

    if isinstance(
        exc,
        (
            RedisError,
            psycopg.OperationalError,
            psycopg.InterfaceError,
            TimeoutError,
            ConnectionError,
            OSError,
        ),
    ):
        return TransientJobError(str(exc), error_code="TRANSIENT_INFRA_ERROR")

    return TransientJobError(str(exc), error_code="UNEXPECTED_WORKER_ERROR")
