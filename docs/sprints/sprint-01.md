# Sprint 1 — Fundação & Spike de Risco (Semana 1)

> **Meta da Sprint:** Subir a fundação poliglota no Docker Compose e validar o **maior risco técnico do projeto na Semana 1**: o export Web (Single-Thread / WebGL2) da Godot 4 rodando dentro do Web Shell HTML/CSS/JS, tocando áudio e recebendo um JSON via `JavaScriptBridge`.  
> **Orçamento estimado:** 12–14h (8 cards de ~1h–1h30)  
> **Ambiente verificado (Card #1):** Java 21 LTS, Godot 4.7.2, Docker `29.10.1` + Docker Compose `v5.8.1` (engine Linux com 12 CPUs / ~16 GB RAM ativos).  
> **Status da Sprint 1:** **CONCLUÍDA (8/8 cards · Decisão GO aprovada)** — pronta para revisão da PR `sprint/01-fundacao-spike` → `main` e início da Sprint 2 (`sprint/02-pytorch-tcn`).

---

## Backlog da Sprint 1

- **Card #1:** `[Infra] #01 - Fundação do Monorepo, AGENTS.md, .gitignore e Blueprint` — **[CONCLUÍDO]**
  - *Critérios:* Estrutura de pastas (`/api`, `/worker`, `/ml`, `/game`, `/web`, `/loadtests`, `/docs`), `AGENTS.md`, `.gitignore`, `.env.example`, `docs/BLUEPRINT.md` e referência visual versionada.
  - *Estimativa:* 1h

- **Card #2:** `[Infra] #02 - Docker Compose Base (PostgreSQL 16 + Redis 7 + Healthchecks)` — **[CONCLUÍDO]**
  - *Critérios:* `docker-compose.yml` subindo `postgres:16-alpine` e `redis:7-alpine` com volumes persistentes, variáveis via `.env` e `healthcheck` validados via `docker compose ps`.
  - *Estimativa:* 1h

- **Card #3:** `[API] #03 - Esqueleto Spring Boot 3 (Java 21) + Endpoint /api/health` — **[CONCLUÍDO]**
  - *Critérios:* Projeto Maven em `/api` (com Maven Wrapper `mvnw`/`mvnw.cmd`), `Dockerfile` multi-stage, endpoint `GET /api/health` verificando conectividade com PostgreSQL e Redis + teste unitário JUnit 5 passando.
  - *Estimativa:* 1h 30m

- **Card #4:** `[Worker] #04 - Esqueleto Python 3.12 + PyTorch CPU + Consumo de Redis Stream` — **[CONCLUÍDO]**
  - *Critérios:* `worker/Dockerfile` baseado em `python:3.12-slim` com `torch`/`torchaudio` CPU + `redis`, loop mínimo lendo 1 mensagem de teste do Redis Stream + teste `pytest` passando.
  - *Estimativa:* 1h 30m

- **Card #5:** `[Docs] #05 - Contrato Oficial EncounterChart JSON v1 + Fixture Demo` — **[CONCLUÍDO]**
  - *Critérios:* Schema em `docs/contracts/encounter-chart.v1.schema.json` definindo `bpm`, `beats[]`, `onsets[]`, `sections[]` e `events[]` + arquivo `web/assets/demos/spike-120bpm.chart.json` validado.
  - *Estimativa:* 1h

- **Card #6:** `[Game] #06 - Spike Godot 4: Cena Mínima de Vitral Pulsando na Batida` — **[CONCLUÍDO]**
  - *Critérios:* Projeto Godot 4.7+ em `/game` (Compatibility / WebGL2), cena `SpikeArena.tscn` tocando um áudio de metrônomo 120 BPM e pulsando um polígono de vitral sincronizado ao relógio de áudio + teste headless em `game/tests/`.
  - *Estimativa:* 1h 30m

- **Card #7:** `[Web/Game] #07 - Spike Crítico: Godot 4 Web Export Embebido no Web Shell + JSBridge` — **[CONCLUÍDO]**
  - *Critérios:* Web Shell inicial em `/web` (esboço visual da tela inicial do `RESONANTIA`) servindo o export Web Single-Thread da Godot via Nginx no Docker Compose, passando o JSON do chart do JS para a Godot via `JavaScriptBridge` com áudio tocando sem travar.
  - *Estimativa:* 2h

- **Card #8:** `[Review] #08 - Validação GO/NO-GO do Godot Web e Fechamento da Sprint 1` — **[CONCLUÍDO]**
  - *Critérios:* Testar no Chrome/Edge (latência de áudio, FPS estável, tamanho do export), registrar decisão GO/NO-GO em `docs/sprints/sprint-01.md`, conferir todos os testes (`JUnit`, `pytest`, `Godot`) e abrir PR de fechamento da Sprint 1.
  - *Estimativa:* 1h

---

## Decisão GO/NO-GO — Godot 4 Web Export (Single-Thread / WebGL2)

- **Veredito oficial:** **GO** — mantemos **Godot `4.7.2.stable` (GL Compatibility / WebGL2 / Single-Thread)** embebido no Web Shell (`/web`) servido via Nginx.
- **Data da validação:** 2026-12-03

### 1. Tamanho Real do Bundle Web Export (`web/game-export/`)

| Artefato | Bruto em Disco | Transferido via Nginx (`gzip`) |
| :--- | :---: | :---: |
| `resonantia.wasm` | 37,68 MB (39.514.754 B) | **11,20 MB** (11.747.624 B) |
| `resonantia.js` | 0,27 MB (279.815 B) | **0,08 MB** (82.893 B) |
| `resonantia.pck` | 0,19 MB (204.220 B) | **0,19 MB** (204.220 B) |
| `resonantia.audio.worklet.js` + `position.worklet.js` | 0,01 MB (10.271 B) | **0,004 MB** (3.675 B) |
| **Total do Export Web** | **38,16 MB** | **11,48 MB (~70% menor em rede)** |

### 2. Validação Cross-Browser Real
- **Navegadores testados:** **Edge, Chrome, Opera GX e Brave** (`http://localhost:3000`).
- **Resultados observados:**
  - Carregamento do runtime WebGL2 sem exigir `SharedArrayBuffer` / headers COOP/COEP estritos.
  - `JavaScriptBridge` bidirecional (`window.ResonantiaBridge`) funcional nos 4 navegadores: envio de `spike-120bpm.chart.json` no clique de `PLAY DEMO` (`JSBRIDGE: READY → OK`) e telemetria contínua (`BAR X.Y | SECTION: CALM / BUILDUP / DROP / COOLDOWN`).
  - Áudio 120 BPM contínuo, animação sincronizada na batida (`0.500s`) desde o primeiro compasso e loop infinito estável após 16s.
  - **Adendo registrado para a Sprint 5:** em todos os 4 navegadores foi observada oscilação de volume no áudio durante a reprodução (em parte ligada à dinâmica intencional do sintetizador em `game/scripts/audio/metronome_audio.gd` — downbeats mais altos e grave adicional na janela `DROP` — e à compressão QOA do WAV; na Sprint 5 validaremos normalização/loudness uniforme e ganho estável nas faixas reais CC0/upload).

### 3. Achados Arquiteturais do Spike (Diretrizes para a Sprint 5)
1. **Modo de Áudio Web Single-Thread:** `PLAYBACK_TYPE_DEFAULT` (`Sample` na Web via `AudioBufferSourceNode`) é obrigatório para áudio limpo e sem engasgos; `PLAYBACK_TYPE_STREAM` em single-thread apresentou silêncio/instabilidade no Opera GX por depender de chunks via `postMessage`.
2. **Relógio Rítmico na Web (`game/scripts/audio/rhythm_clock.gd`):** o `PositionWorklet` da Godot 4.7.2 possui dois comportamentos upstream que quebram jogos rítmicos (delay de 1,0s no parâmetro `reset` — Issue #119355 — e contador sem wrap em loops). Contornado definitivamente usando relógio monotônico (`Time.get_ticks_usec()` ancorado no start + compensação segura de `output_latency` + wrap `fmod` por ciclo) no runtime Web, mantendo `get_playback_position()` nativo no Desktop.
3. **Nginx Híbrido (`web/nginx.conf`):** uso de `resolver 127.0.0.11` dinâmico no proxy `/api/` garante que o Web Shell suba em `STATIC DEMO` mesmo com a API desligada e detecte `API ONLINE` automaticamente quando a API estiver saudável.

### 4. Conferência Final de Testes & Infra (45/45 Testes Passando · 5/5 Serviços Healthy)

| Camada / Verificação | Comando Executado | Resultado |
| :--- | :--- | :---: |
| **API Java 21 / Spring Boot 3** | `api\mvnw.cmd -B test` (JUnit 5) | **8/8 PASS** (5,11s) |
| **Worker Python 3.12 / PyTorch CPU** | `docker build --target test ./worker` + `pytest -v /app/tests` | **22/22 PASS** |
| **Contrato `EncounterChart JSON v1`** | `pytest -v /repo/docs/contracts/test_encounter_chart_contract.py` | **9/9 PASS** |
| **Godot 4.7.2 Headless** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` | **6/6 PASS** |
| **Docker Compose Full Stack** | `docker compose up -d --build` + `docker compose ps` | **5/5 `(healthy)`** (`postgres`, `redis`, `api`, `worker`, `web`) |
| **Proxy `/api/health` via Nginx** | `GET http://localhost:3000/api/health` | **HTTP 200 `UP`** (`postgres: UP`, `redis: PONG`) |
