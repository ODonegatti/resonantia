# Sprint 7.5 — Polimento, Redesign Anti-AI-Slop, Moderação com Login Admin, TikTok Long-Audio & Compliance

> **Meta da Sprint:** Sprint intermediária de polimento e endurecimento do **RESONANTIA** antes da **Sprint 8 (Deploy Público & Portfólio)**:
> 1. **Segurança & Moderação Owner-Only:** Autenticação exclusiva do Administrador (sessão `HttpOnly` em Redis, mantendo **zero login/contas/JWT para jogadores**), isolamento de quarentena (`PENDING_REVIEW` → `APPROVED` no Setlist público), `blocked_track_hashes` e sanitização **CDR** (*Content Disarm & Reconstruction* via `ffprobe` + re-encode `ffmpeg`) contra áudios maliciosos e *decompression bombs*;
> 2. **Qualidade & Áudios Longos via TikTok:** Fluxo assíncrono (`202 Accepted` + `media_imports`), pré-checagem de duração antes do download, `-f bestaudio/best`, bitrate adaptativo (**256 kbps** até 6 min / **192 kbps** até 10 min / teto `30 MB`) e timeouts ajustados no worker;
> 3. **UX Pós-Partida Godot ↔ Web (`WebBridge v2.2`):** A tela de registro de pontuação e ranking só abre **depois** que a tela de Vitória/Derrota in-canvas (`RunSummaryOverlay`) for fechada;
> 4. **Redesign Anti-AI-Slop (`impeccable`) & Minimalismo:** Reformulação da interface Web Shell deixando a arena Godot protagonista, removendo 100% do jargão técnico de arquitetura (`JSBRIDGE`, `WEBGL2`, `TCN`, `X-Cache`, `SHA-256`, `REDIS`, `PYTORCH`, `yt-dlp + ffmpeg`) da visão do jogador, com fluxo **sessão local em RAM para qualquer áudio + aprovação Admin para o Setlist** e painel discreto de Curadoria Admin;
> 5. **Compliance & Copyright:** Mapeamento completo de riscos jurídicos, TikTok ToS, direitos autorais/DMCA/Marco Civil, LGPD e licenças OSS.
>
> **Orçamento estimado:** 13h–16h (7 cards em 4 fases)  
> **Branch ativa:** `sprint/07.5-polish-security-ux` (criada a partir da `main` pós-PR #8 `e629f84`)  
> **Status da Sprint 7.5:** **CONCLUÍDA — PRONTA PARA REVISÃO E PR (`sprint/07.5-polish-security-ux` → `main`)**

---

## Matriz da Missão (`/maestro`) & Autonomia

| Fase / Cards | Foco | Skills / MCPs | Sua participação |
| :--- | :--- | :--- | :--- |
| **Fase 1 (Cards #1–#3)** | `/api` + `/worker` + Infra: Login Admin, Quarentena do Setlist, Sanitização CDR e TikTok Assíncrono Long-Audio | `systematic-debugging`, `test-driven-development` + `context7` | Nenhuma (validado no Checkpoint final) |
| **Fase 2 (Card #4)** | `/game` + `/web`: Pós-Partida Godot ↔ `WebBridge v2.2` (Score só após fechar Vitória/Derrota) | `godot-gdscript`, `godot-gdscript-headless-testing`, `game-ui-ux` | Nenhuma (validado ao vivo) |
| **Fase 3 (Card #5)** | `/web`: Redesign Anti-AI-Slop & Minimalismo (`impeccable`), Sessão Local vs. Setlist e Painel Curadoria Admin | `impeccable`, `frontend-design` + `playwright` (`preset web`) | Revisão visual pós-inspeção |
| **Fase 4 (Cards #6–#7)** | `/docs/legal`: Mapeamento Jurídico/Copyright, Regressão do Monorepo, Higiene MCP (`preset leve`) & PR | `verification-before-completion`, `requesting-code-review` | **ALTA — Playtest final & Merge da PR** |

---

## Backlog da Sprint 7.5

- [x] **Card #1:** `[Security/DB] #01 - Flyway V4 (Moderação do Setlist, Blocklist & Media Imports) + Login Admin (Sessão Redis HttpOnly) + Isolamento Público`
- [x] **Card #2:** `[Security/Media] #02 - Pipeline CDR de Sanitização de Áudio (ffprobe + re-encode ffmpeg) & Headers/Containers Defensivos`
- [x] **Card #3:** `[Worker/TikTok] #03 - Extração TikTok Assíncrona (202 Accepted), Bitrate 256/192 kbps & Suporte a Áudios Longos (600s / 30 MB)`
- [x] **Card #4:** `[Game/UX] #04 - Fluxo Pós-Partida Godot ↔ WebBridge v2.2 (Modal de Score somente após fechar Vitória/Derrota)`
- [x] **Card #5:** `[Design/Web] #05 - Reformulação Visual Anti-AI-Slop (impeccable), Minimalismo sem Jargão Técnico & Painel Login/Curadoria Admin`
- [x] **Card #6:** `[Legal/Docs] #06 - Mapeamento de Riscos Jurídicos, Copyright, Takedown & Licenças OSS`
- [x] **Card #7:** `[QA/PR] #07 - Regressão Completa do Monorepo, Validação Ao Vivo, Fechamento da Sprint 7.5 & PR para main`

---

## Evidências de QA Executadas ao Final da Sprint

| Camada | Comando | Resultado Observado |
| :--- | :--- | :--- |
| `/api` (Java 21) | `.\api\mvnw.cmd -f api\pom.xml -B test` | **130/130 PASS** (0 falhas, 0 skips) |
| `/worker` (Python 3.12) | `docker run --rm resonantia-worker-test` | **97/97 PASS** (inclui CDR `ffmpeg` real e extrator TikTok longo) |
| `/ml` (PyTorch TCN) | `docker run --rm -v "${PWD}:/repo" -w /repo/ml resonantia-ml-test pytest -v` | **90/90 PASS** (0 falhas, 0 skips) |
| `/docs/contracts` & `/loadtests` | `pytest -v docs/contracts/test_encounter_chart_contract.py loadtests/tests/test_aggregate_benchmarks.py` | **13/13 PASS** (12 contrato + 1 benchmarks) |
| `/web` (JS Unit) | `node --test web/tests/*.test.mjs` | **27/27 PASS** (5 suítes, inclui Auth/Moderação Admin e polling TikTok) |
| `/game` (Godot 4.7 Headless + Web) | `godot_console --headless` (`run_all_tests.gd` + `test_spike_arena.gd`) | **36/36 + 6/6 PASS** (`resonantia.pck`: `1.10 MB` / `1,150,956 bytes`) |
| Stack Ao Vivo + E2E Browser/Segurança | `docker compose up -d --build --scale worker=4` + Chromium Headless + E2E CDR/Moderação | 9 containers healthy; desktop `1440x900` (`scrollWidth=1440`, `canvasRatio=0.791`) e mobile `390x844` (`scrollWidth=390`), `0` console/network errors; CDR `415`/`422`, quarentena `404` vs `200`, Login Admin `HttpOnly`, Aprovação, Recusa + Blocklist `403` |

---

## Definition of Done

- [x] Todas as 7 camadas do monorepo (`api`, `worker`, `docs/contracts`, `loadtests`, `ml`, `game`, `web`) verdes (`0` falhas, `0` skips);
- [x] `resonantia.pck < 2 MB` no Web Export Single-Thread (`1.10 MB`);
- [x] Auditoria visual (`impeccable`) + capturas em Chromium headless (`desktop` e `mobile`) sem regressões de layout e zero jargão técnico na UI;
- [x] Documentos legais completos em `docs/legal/` e `THIRD-PARTY-NOTICES.md`;
- [x] Preset leve dos MCPs restaurado ao final (`toggle-mcp.ps1 preset leve`) e branch `sprint/07.5-polish-security-ux` pronta para PR para `main`.
