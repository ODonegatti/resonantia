# Blueprint Oficial — **RESONANTIA**

> **Autor:** Giovanni Araujo Donegatti (`ODonegatti`)  
> **Horizonte:** 2 meses (8 semanas · 1–3h/dia · orçamento realista de **100h MVP + 20h margem**)  
> **Objetivo Principal:** Projeto de portfólio **100% finalizado**, focado em **escalabilidade comprovada**, **PyTorch + IA local real** e **experiência jogável diretamente no navegador**.

![Referência Visual Oficial — RESONANTIA](design-refs/start-screen-concept.jpg)

---

## 1. Salto Técnico em Relação ao `efficientia-servlet`

| Dimensão | Base Consolidada (`efficientia-servlet`) | Salto no **RESONANTIA** |
| :--- | :--- | :--- |
| **Back-End Java** | Jakarta EE 11 (Servlets/JSP), JDBC puro, HikariCP, `TratadorExcecaoBanco`. | **Spring Boot 3 (Java 21)**, REST API enxuta, `@RestControllerAdvice`, Flyway migrations e ingestão assíncrona (`202 Accepted`). |
| **Escalabilidade SQL & Cache** | 13 tabelas normalizadas, ENUMs, constraints `CHECK`, consultas síncronas. | **Zero N+1**, paginação indexada, **PostgreSQL 16 (JSONB + índices compostos)** e **Redis 7** (Cache-Aside, `ZSET` rankings, Rate Limiting). |
| **Processamento Assíncrono** | Fluxo CRUD síncrono request-response. | **Redis Streams (Consumer Groups)** + **Pool horizontal de Workers Python/PyTorch (`--scale worker=4`)** + deduplicação **SHA-256** + retry/DLQ. |
| **Inteligência Artificial** | IA usada como ferramenta de apoio/documentação. | **Rede Neural TCN/CNN leve própria em PyTorch** (`torchaudio`), treinada e avaliada com **F1-Score (onset/beat)** e latência real em CPU. |
| **Provas de Escala** | Testes unitários JUnit 5. | **Suíte k6 reproduzível** provando throughput (1 vs 2 vs 4 workers), cache hit `< 20ms p95` e rate limit `429`. |
| **Produto & Apresentação** | Painel corporativo tradicional. | **Site público jogável 24/7** (Web Shell + **Godot 4 WebGL2**) com estética **Vitral Gótico Luminoso** 100% procedural + aba `BENCHMARKS`. |

---

## 2. Conceito & Identidade Visual (**Vitral Gótico Luminoso**)

**RESONANTIA** é uma **Arena de Combate Rítmico (ARPG Rítmico)** ambientada em uma catedral gótica abissal onde vitrais prismáticos reagem à música em tempo real.

### Mapeamento Áudio (PyTorch) → Paleta de Vitral (Godot 4)
| Elemento / Cor | Hex Base | Papel no Motor PyTorch & Gameplay |
| :--- | :---: | :--- |
| **Abismo Gótico & Chumbo** | `#06060B` / `#12121A` | Fundo, silhuetas de arcos góticos em paralaxe e divisórias metálicas dos vitrais. |
| **Ciano Elétrico (Prisma)** | `#00E5FF` / `#38BDF8` | **Agudos (`high`) & Jogador:** contorno neon do Cavaleiro, lâmina prismática, Dash rítmico e flash `PERFECT`. |
| **Ametista & Violeta** | `#A855F7` / `#7C3AED` | **Pulso Base (`beat_prob`):** anéis da rosácea do chão/fundo pulsando no tempo da música. |
| **Esmeralda Luminosa** | `#10B981` / `#34D399` | **Médios (`mid`) & `onsets`:** telegrafia e disparos dos inimigos **Prismas**. |
| **Rubi & Âmbar Flamejante** | `#F43F5E` / `#F59E0B` | **Graves (`bass`) & `DROP/CLIMAX`:** ondas de choque, feixes de luz e entrada do Boss (**Serafim da Rosácea**). |
| **Ouro / Latão Envelhecido** | `#D9A441` | **UI do Web Shell:** molduras finas dos botões (`PLAY DEMO`, `UPLOAD TRACK`, `CALIBRATE AUDIO`, `BENCHMARKS`). |

### Dois Modos de Execução
- **Site Público 24/7 (Estático, R$ 0,00, sem PC ligado):** joga imediatamente 4–5 faixas CC0/Royalty-Free já analisadas pelo modelo PyTorch + exibe a aba `BENCHMARKS` com métricas reais.
- **Modo Completo Local (`docker compose up --scale worker=4`):** ativa upload de qualquer `MP3/WAV/OGG`, fila Redis + workers PyTorch em tempo real (SSE), badge de cache hit SHA-256 e ranking ao vivo em PostgreSQL + Redis.

---

## 3. Arquitetura

```mermaid
flowchart LR
    User["Jogador / Recrutador (Browser)"] --> Web["Web Shell HTML/CSS/JS + Godot 4 WebGL2"]

    subgraph LocalFullStack["Modo Completo (docker compose up --scale worker=N)"]
        Web -->|"POST /api/tracks (MP3/WAV) & SSE"| API["Spring Boot 3 API (Java 21)"]
        API -->|"Rate Limit + SHA-256 Cache + ZSET Ranking"| Redis[("Redis 7 (Cache + Streams + RateLimit)")]
        API -->|"Tracks, Jobs, Beatmaps JSONB, Runs"| PG[("PostgreSQL 16")]
        Redis -->|"Consumer Group: audio-workers"| W1["PyTorch Worker 1 (CPU TCN)"]
        Redis -->|"Consumer Group: audio-workers"| W2["PyTorch Worker 2 (CPU TCN)"]
        Redis -->|"Consumer Group: audio-workers"| WN["PyTorch Worker N (CPU TCN)"]
        W1 -->|"EncounterChart JSON + Métricas"| PG
        W2 -->|"EncounterChart JSON + Métricas"| PG
        WN -->|"EncounterChart JSON + Métricas"| PG
        W1 -.->|"Falha após 3x"| DLQ["Redis DLQ (tracks:dlq)"]
    end

    subgraph PublicSite["Site Público 24/7 (Zero Custo / Sem PC Ligado)"]
        Web -.->|"Fallback automático sem API"| StaticDemos["Faixas CC0 + Beatmaps JSON Pré-Gerados + Relatório k6"]
    end
```

---

## 4. Os 4 Pilares Técnicos

### 4.1. Motor Musical em PyTorch (`/ml`, `/worker`)
- **Entrada:** `torchaudio` (`22.05 kHz`, mono) → Log-Mel Spectrogram (`80` bandas, `hop_length=256`, `~11.6 ms/frame`).
- **Modelo:** **Conv2D Frontend + Dilated TCN** compacta (~300K–500K parâmetros, pesos `.pt` de 1.5–3 MB) otimizada para CPU (~1–3s por música de 3 min).
- **Saídas:** `beat_prob(t)`, `onset_prob(t)`, bandas `bass/mid/high` e seções (`CALM`, `BUILDUP`, `DROP`, `COOLDOWN`).
- **Determinismo:** seed derivada do `SHA-256` da música → mesmo `EncounterChart JSON v1` para todos os jogadores.

### 4.2. Back-End Poliglota & Banco (`/api`)
- **Endpoints:** `POST /api/tracks`, `GET /api/jobs/{jobId}/stream` (SSE), `GET /api/tracks/{sha256}/chart`, `POST /api/tracks/{sha256}/runs`, `GET /api/tracks/{sha256}/leaderboard`.
- **PostgreSQL 16 (4 tabelas):** `tracks`, `analysis_jobs`, `beatmaps` (`JSONB`), `runs` (índice composto `(track_sha256, score DESC)`).
- **Redis 7:** Streams + Consumer Groups, cache `SHA-256`, `ZSET` de leaderboard, Rate Limiter.

### 4.3. Jogo em Godot 4 (`/game`)
- **1 Arena circular** de vitral + Rosácea-equalizador ao fundo + silhuetas de arcos góticos.
- **Player (Cavaleiro Prismático):** mover 8 direções, Dash/Escudo rítmico e Golpe Prismático julgado em ms (`PERFECT ±45ms`, `GREAT ±90ms`, `OFF-BEAT`).
- **Hard Cap de 3 Inimigos:**
  1. `Shard` (melee de vitral que telegrafa 1 batida antes e estilhaça ao morrer);
  2. `Prisma` (ranged que dispara nos `onsets`);
  3. `Serafim da Rosácea` (Boss que entra nas seções `DROP / CLIMAX`).

### 4.4. Provas de Escalabilidade (`/loadtests` com k6)
1. `scale-workers.js` — 1 vs 2 vs 4 workers PyTorch em rajada de áudios distintos.
2. `dedup-cache.js` — 200 uploads concorrentes repetidos validando cache hit SHA-256 (`p95 < 25ms`).
3. `leaderboard-stress.js` — 150–300 VUs em rankings (`Redis ZSET`) + escrita de runs (`PostgreSQL`) + validação de `429`.

---

## 5. Cronograma de 8 Semanas (~100–120h · 1–3h/dia)

| Semana | Foco | Definition of Done | Horas |
| :---: | :--- | :--- | :---: |
| **S1** | Spike de Risco & Fundação | Monorepo + Docker Compose base + **Godot 4 Web Export rodando no Web Shell tocando áudio + recebendo JSON via JSBridge** | 12–14h |
| **S2** | PyTorch: Dataset & Treino TCN | Pipeline `torchaudio` + treino/validação TCN + pesos `.pt` + relatório F1-score e latência CPU | 14–16h |
| **S3** | Audio-to-Encounter & Worker | Gerador determinístico `EncounterChart JSON v1` + Worker Redis Streams + retry/DLQ + `pytest` | 12–15h |
| **S4** | Spring Boot API & Escala | Endpoints REST + SSE + Flyway + dedup SHA-256 + Redis `ZSET` + Rate Limiter + JUnit 5 | 14–16h |
| **S5** | Godot 4: Arena, Sync & Cavaleiro | Relógio de áudio + calibração ms + shaders de vitral + Cavaleiro com julgamento `PERFECT/GREAT/OFF-BEAT` | 12–15h |
| **S6** | Godot 4: Inimigos & Serafim Boss | `Shard`, `Prisma`, `Serafim da Rosácea` lendo JSON + estilhaço de vidro + telemetria pós-partida | 14–16h |
| **S7** | Integração E2E & k6 | Fluxo completo + execução real dos 3 cenários k6 + 4–5 faixas CC0 pré-processadas | 12–14h |
| **S8** | Deploy do Site & Portfólio | Site estático 24/7 + aba `BENCHMARKS` + README sênior + vídeo 60s + atualização no `ODonegatti.github.io` | 10–14h |
