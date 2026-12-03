# syntax=docker/dockerfile:1

FROM python:3.12-slim AS base

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    TORCH_NUM_THREADS=4

WORKDIR /app

# Dependencias nativas para decodificacao confiavel de WAV, OGG, FLAC, AU e MP3
RUN apt-get update \
    && apt-get install -y --no-install-recommends libsndfile1 ffmpeg \
    && rm -rf /var/lib/apt/lists/*

# Camada isolada para wheels CPU do PyTorch/torchaudio (paridade exata com /worker)
COPY requirements-torch.txt ./
RUN pip install --index-url https://download.pytorch.org/whl/cpu -r requirements-torch.txt

COPY requirements.txt pyproject.toml ./
RUN pip install -r requirements.txt

COPY src ./src
RUN pip install --no-deps .

FROM base AS test

COPY requirements-dev.txt ./
RUN pip install -r requirements-dev.txt

COPY tests ./tests
CMD ["pytest", "-v"]

FROM base AS train

ENTRYPOINT ["python"]
