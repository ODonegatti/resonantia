# Sprint 1 — Fundação & Spike de Risco (Semana 1)

> **Meta da Sprint:** Subir a fundação poliglota no Docker Compose e validar o **maior risco técnico do projeto na Semana 1**: o export Web (Single-Thread / WebGL2) da Godot 4 rodando dentro do Web Shell HTML/CSS/JS, tocando áudio e recebendo um JSON via `JavaScriptBridge`.  
> **Orçamento estimado:** 12–14h (8 cards de ~1h–1h30)  
> **Ambiente verificado (Card #1):** Java 21 LTS, Godot 4.7.2, Docker `29.10.1` + Docker Compose `v5.8.1` (engine Linux com 12 CPUs / ~16 GB RAM ativos).  
> **Próximo card para a próxima sessão:** **Card #7 (Spike Crítico: Godot 4 Web Export Embebido no Web Shell + JSBridge)**.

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

- **Card #7:** `[Web/Game] #07 - Spike Crítico: Godot 4 Web Export Embebido no Web Shell + JSBridge` — **[PENDENTE]**
  - *Critérios:* Web Shell inicial em `/web` (esboço visual da tela inicial do `RESONANTIA`) servindo o export Web Single-Thread da Godot via Nginx no Docker Compose, passando o JSON do chart do JS para a Godot via `JavaScriptBridge` com áudio tocando sem travar.
  - *Estimativa:* 2h

- **Card #8:** `[Review] #08 - Validação GO/NO-GO do Godot Web e Fechamento da Sprint 1` — **[PENDENTE]**
  - *Critérios:* Testar no Chrome/Edge (latência de áudio, FPS estável, tamanho do export), registrar decisão GO/NO-GO em `docs/sprints/sprint-01.md`, conferir todos os testes (`JUnit`, `pytest`, `Godot`) e abrir PR de fechamento da Sprint 1.
  - *Estimativa:* 1h
