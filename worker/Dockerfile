# syntax=docker/dockerfile:1

FROM python:3.12-slim AS base

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Camada isolada para wheels CPU do PyTorch/torchaudio (evita download de CUDA e maximiza cache)
COPY requirements-torch.txt ./
RUN pip install --index-url https://download.pytorch.org/whl/cpu -r requirements-torch.txt

# Dependências nativas para decodificação confiável de WAV, OGG, FLAC e MP3
RUN apt-get update \
    && apt-get install -y --no-install-recommends libsndfile1 ffmpeg \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt pyproject.toml ./
RUN pip install -r requirements.txt

COPY src ./src
COPY models ./models
RUN pip install --no-deps .

FROM base AS test

COPY requirements-dev.txt ./
RUN pip install -r requirements-dev.txt

COPY tests ./tests
CMD ["pytest", "-v"]

FROM python:3.12-slim AS media-extractor

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/* \
    && pip install "yt-dlp>=2025.1.15"

COPY src/resonantia_worker/tiktok_extractor.py /app/tiktok_extractor.py

RUN groupadd --gid 10001 resonantia \
    && useradd --uid 10001 --gid 10001 --create-home --home-dir /home/resonantia --shell /sbin/nologin resonantia \
    && chown -R resonantia:resonantia /app

USER resonantia
EXPOSE 8090

ENTRYPOINT ["python", "/app/tiktok_extractor.py"]

FROM base AS runtime

RUN groupadd --gid 10001 resonantia \
    && useradd --uid 10001 --gid 10001 --create-home --home-dir /home/resonantia --shell /sbin/nologin resonantia \
    && mkdir -p /data/uploads \
    && chown -R resonantia:resonantia /app /data/uploads \
    && chmod 755 /data/uploads

USER resonantia

ENTRYPOINT ["python", "-m", "resonantia_worker"]
