"""Publicação estruturada de mensagens falhas na Dead-Letter Queue (`resonantia:tracks:dlq`)."""

from __future__ import annotations

from collections.abc import Mapping
from datetime import datetime, timezone
from typing import Any, Literal, Protocol

DlqErrorType = Literal["PERMANENT", "MAX_RETRIES_EXCEEDED"]

_RESERVED_DLQ_KEYS: frozenset[str] = frozenset(
    {
        "original_stream_id",
        "error_type",
        "error_code",
        "error_message",
        "delivery_count",
        "worker_id",
        "failed_at",
    }
)


class RedisDlqClient(Protocol):
    """Subconjunto tipado da API Redis para gravação em Stream DLQ (`XADD`)."""

    def xadd(self, name: str, fields: Mapping[str, Any]) -> Any: ...


def _utc_iso_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


class DeadLetterPublisher:
    """Publica jobs permanentes ou com estouro de tentativas em `resonantia:tracks:dlq`."""

    def __init__(
        self,
        client: RedisDlqClient,
        *,
        dlq_key: str = "resonantia:tracks:dlq",
    ) -> None:
        self._client = client
        self._dlq_key = dlq_key

    @property
    def dlq_key(self) -> str:
        """Retorna o nome do stream DLQ configurado."""
        return self._dlq_key

    def publish(
        self,
        *,
        original_stream_id: str,
        original_payload: Mapping[str, str],
        error_type: DlqErrorType,
        error_code: str,
        error_message: str,
        delivery_count: int,
        worker_id: str,
        failed_at: str | None = None,
    ) -> str:
        """Grava entrada na DLQ preservando campos originais + metadados da falha."""
        fields: dict[str, str] = {
            key: str(val)
            for key, val in original_payload.items()
            if key not in _RESERVED_DLQ_KEYS
        }
        fields.update(
            {
                "original_stream_id": original_stream_id,
                "error_type": error_type,
                "error_code": (error_code or "WORKER_FAILED").strip()[:64],
                "error_message": (error_message or "Falha sem descrição").strip()[:2000],
                "delivery_count": str(max(1, int(delivery_count))),
                "worker_id": worker_id,
                "failed_at": failed_at if failed_at is not None else _utc_iso_now(),
            }
        )
        entry_id = self._client.xadd(self._dlq_key, fields)
        return entry_id.decode("utf-8") if isinstance(entry_id, bytes) else str(entry_id)
