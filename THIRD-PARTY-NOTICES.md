# Third-Party Software & Media Notices — RESONANTIA

Este documento lista os componentes de código aberto, ferramentas externas e mídias CC0 integradas ao projeto **RESONANTIA**, conforme identificados nos manifestos e `Dockerfiles` do repositório.

---

## 1. Motor de Jogo e Frontend

| Componente | Uso no Projeto | Licença |
| :--- | :--- | :--- |
| **Godot Engine (`4.7.2`)** | Motor da arena 2D/WebGL2 (`GL Compatibility` Single-Thread Export) | **MIT License** |
| **Nginx (`1.27-alpine`)** | Servidor HTTP estático do `/web` e proxy reverso `/api` | **2-Clause BSD License** |
| **Cinzel / Plus Jakarta Sans / JetBrains Mono** | Tipografia da interface Web | **SIL Open Font License 1.1 (OFL)** |

---

## 2. Back-end API (`/api`) e Persistência

| Componente | Versão / Escopo | Licença |
| :--- | :--- | :--- |
| **Java 21 / Spring Boot (`3.5.12`)** | `spring-boot-starter-{web,jdbc,data-redis,validation,test}` | **Apache License 2.0** |
| **Flyway (`flyway-core`, `flyway-database-postgresql`)** | Migrations versionadas (`V1`–`V4`) | **Apache License 2.0** |
| **PostgreSQL (`16-alpine`) & `postgresql` JDBC** | Banco relacional + driver JDBC | **PostgreSQL License** / **BSD-2-Clause** |
| **Redis (`7-alpine`)** | Cache de charts/leaderboard, Streams, Rate Limit e sessões | **RSALv2 / SSPLv1** |

---

## 3. Audio Worker & ML Pipeline (`/worker`, `/ml`)

| Componente | Versão / Escopo | Licença | Observações de Distribuição |
| :--- | :--- | :--- | :--- |
| **PyTorch & torchaudio (`2.6.0` CPU)** | Rede neural TCN e extração espectral | **BSD-3-Clause** | — |
| **NumPy (`>=2.1.0`), SciPy (`>=1.14.0`)** | Processamento numérico e DSP | **BSD-3-Clause** | — |
| **SoundFile (`>=0.13.0`) + `libsndfile1`** | Leitura de arquivos PCM/WAV/OGG | **BSD-3-Clause** (`libsndfile1`: **LGPL-2.1**) | Linkagem dinâmica via sistema operacional |
| **psycopg (`>=3.2.0`)** | Persistência de jobs/charts em PostgreSQL | **LGPL-3.0-or-later** | — |
| **redis-py (`>=5.2.0`)** | Consumer group Redis Streams | **MIT License** | — |
| **jsonschema (`>=4.23.0`)** | Validação estrita do contrato `EncounterChart v1` | **MIT License** | — |

---

## 4. Sanitização de Mídia (CDR) e Extrator Externo

| Componente | Uso no Projeto | Licença | Atenção ao Redistribuir Imagens Docker |
| :--- | :--- | :--- | :--- |
| **FFmpeg / ffprobe (`ffmpeg`)** | Invocado como subprocesso CLI separado em `/api` (CDR obrigatório) e `media-extractor` (transcodificação MP3) | **LGPL v2.1+ / GPL v2+** *(conforme pacotes e codecs habilitados pelo repositório Debian da imagem base, ex. `libmp3lame` / `libx264`)* | Caso distribua imagens Docker pré-compiladas para terceiros, disponibilize os avisos e fontes correspondentes ou utilize compilação estritamente LGPL compatível com sua política de distribuição. |
| **yt-dlp (`>=2025.1.15`)** | Extração de áudio exclusivamente no serviço isolado `media-extractor` quando `TIKTOK_IMPORT_ENABLED=true` | **The Unlicense** | Uso sujeito aos Termos de Serviço da plataforma de origem; manter `TIKTOK_IMPORT_ENABLED=false` em deploys públicos. |

---

## 5. Catálogo Musical Oficial (`/web/assets/demos/`)

As 5 faixas pré-processadas de demonstração no diretório `web/assets/demos/` (`catalog.json`) são distribuídas sob licença **Creative Commons Zero (`CC0 1.0 Universal` — Domínio Público)** para livre execução e teste offline/online da arena.
