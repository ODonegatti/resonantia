# Sprint 8 — Aba `Desempenho`, Deploy Público 24/7 & Portfólio Sênior (Semana 8)

> **Meta da Sprint:** Fechar o MVP **100%** do **RESONANTIA** com qualidade de portfólio sênior: habilitar a aba/modal interativa **`Desempenho`** (`#btn-benchmarks`) consumindo exclusivamente métricas reais de [`web/assets/benchmarks/benchmarks.v1.json`](../../web/assets/benchmarks/benchmarks.v1.json) na estética *Cathedral Minimalism*, publicar o site estático **24/7 (R\$ 0,00)** via GitHub Pages com export Web Single-Thread da Godot `4.7.2-stable` automatizado no CI, produzir capturas reais + **`README.md` sênior**, montar o **vídeo demo de 60 segundos**, preparar a entrada oficial do portfólio **`ODonegatti.github.io`** e validar 100% das 7 suítes do monorepo antes da PR final para `main`.  
> **Orçamento estimado:** 11h 30m (6 cards · dentro da janela de 10–14h do [`docs/BLUEPRINT.md`](../BLUEPRINT.md))  
> **Branch ativa:** `sprint/08-deploy-portfolio` (criada a partir da `main` em `324fb91`, pós-merge da PR #9 / Sprint 7.5)  
> **Status da Sprint 8:** **EM EXECUÇÃO (Fase 0–1)**

---

## Matriz da Missão (`/maestro`) & Autonomia

| Fase / Cards | Foco | MCPs & Skills | Sua participação |
| :--- | :--- | :--- | :--- |
| **Fase 0** | Setup da branch `sprint/08-deploy-portfolio`, registro de `docs/sprints/sprint-08.md` e atualização de `AGENTS.md` | `writing-plans` | Nenhuma |
| **Fase 1 (Card #1)** | `/web`: Módulo `benchmarks-core.js` + modal **`Desempenho`** (`benchmarks-modal.js`) + gráficos SVG/CSS responsivos + `benchmarks-modal.test.mjs` | `test-driven-development`, `impeccable`, `frontend-design` + `browser` subagent | Validado no Checkpoint #1 |
| **Fase 2 (Cards #2–#3)** | CI `.github/workflows/deploy-pages.yml` (Godot `4.7.2-stable` headless export + Pages) + OpenGraph + 4 screenshots reais + **`README.md` sênior** | `godot-export`, `impeccable`, `copywriting` + `context7` / `fetch` | **MÉDIA** — Ativar *Pages: GitHub Actions* & Checkpoint #1 |
| **Fase 3 (Cards #4–#5)** | Roteiro & montagem do **vídeo demo de 60s** (`1080p 60fps`) + pacote oficial de atualização para **`ODonegatti.github.io`** | `video`, `editing`, `copywriting` + `ffmpeg-mcp` | **MÉDIA/ALTA** — Aprovar vídeo 60s & entrada do portfólio |
| **Fase 4 (Card #6)** | Regressão completa das **7 camadas**, smoke no site público 24/7, fechamento da Sprint 8 & PR para `main` | `verification-before-completion`, `requesting-code-review` | **ALTA — Checkpoint #2 & Merge da PR** |

---

## Backlog da Sprint 8

- [x] **Card #1:** `[Web/Benchmarks] #01 - Painel Visual Interativo "Desempenho" (PyTorch TCN + k6) em Estética Cathedral Minimalism` — **[CONCLUÍDO]**
  - *Critérios:* Criar `web/js/benchmarks-core.js` (validação de schema + derivação de view-model com zero `NaN` e formatadores pt-BR) e `web/js/benchmarks-modal.js` (lazy-load de `./assets/benchmarks/benchmarks.v1.json`, 4 KPIs de destaque, 2 abas: **Escalabilidade Back-End · k6** e **Rede Neural Local · PyTorch CPU**, barras SVG/CSS responsivas para `1W/2W/4W`, distribuição de jobs por worker, `200 VUs` dedup, `300 VUs` Redis `ZSET` + `429`, Macro-F1 por dataset e breakdown de latência CPU `1T/2T/4T`); habilitar `#btn-benchmarks` em `web/index.html` integrado ao `activeModalCount` em `web/js/main.js`; cobrir com `web/tests/benchmarks-modal.test.mjs` (`node --test`) e inspeção em Chromium (`1440x900` e `390x844`).
  - *Estimativa:* 2h 30m

- [x] **Card #2:** `[Deploy/CI] #02 - Pipeline GitHub Pages (Export Godot 4.7.2 CI), Preview OpenGraph & Auditoria Estática em Subpath` — **[CONCLUÍDO]**
  - *Critérios:* Criar `.github/workflows/deploy-pages.yml` com cache de Godot `4.7.2-stable` + templates Web, gate de testes headless (`test_spike_arena.gd` + `run_all_tests.gd`), `--export-release "Web"`, `node --test web/tests/*.test.mjs`, sanitização do artefato estático (excluindo `/tests/`, `Dockerfile`, `nginx.conf` e incluindo `.nojekyll`) e publicação via `actions/deploy-pages`; adicionar `web/assets/og-preview.jpg` + tags OpenGraph/Twitter em `web/index.html`; validar localmente a aplicação servida sob subpath `/resonantia/` sem API.
  - *Estimativa:* 2h 00m

- [x] **Card #3:** `[Docs/README] #03 - Capturas Oficiais da Arena & README.md Sênior Completo` — **[CONCLUÍDO]**
  - *Critérios:* Gerar 4 screenshots reais em `docs/design-refs/screenshots/` (`01-arena-cathedral.png`, `02-setlist-catalog.png`, `03-upload-sse-flow.png`, `04-benchmarks-panel.png`); reescrever `README.md` com link do site 24/7, diagrama Mermaid (Modo Estático vs Full-Stack Docker `--scale worker=4`), tabelas exatas de PyTorch e k6 extraídas de `benchmarks.v1.json`, guia de execução local, suítes das 7 camadas e links legais (`THIRD-PARTY-NOTICES.md`, `CREDITS.md`, `docs/legal/`).
  - *Estimativa:* 2h 00m

- [x] **Card #4:** `[Portfolio/Video] #04 - Roteiro Cronometrado, Captura & Montagem do Vídeo Demo de 60 Segundos` — **[CONCLUÍDO]**
  - *Critérios:* Criar `docs/portfolio/demo-video-60s-script.md` com decupagem 0–60s cobrindo arena no `DROP`, fluxo `Nova Música` + SSE + `SHA-256`, painel `Desempenho`, ranking e site 24/7; montar vídeo `1080p` leve com `ffmpeg` / `ffmpeg-mcp` pronto para GitHub/LinkedIn/portfólio.
  - *Estimativa:* 2h 00m

- [x] **Card #5:** `[Portfolio/Site] #05 - Pacote Oficial & Atualização do Portfólio ODonegatti.github.io` — **[CONCLUÍDO]**
  - *Critérios:* Gerar `docs/portfolio/odonegatti-portfolio-entry.md` com copy PT-BR e EN, destaque do salto técnico sobre `efficientia-servlet`, métricas reais verificadas e snippet pronto (HTML/Markdown) para publicação em `ODonegatti.github.io` (ou aplicar diretamente se o repositório local estiver disponível).
  - *Estimativa:* 1h 30m

- [ ] **Card #6:** `[QA/PR] #06 - Regressão Completa das 7 Camadas, Validação em Produção Pública & PR Final para main`
  - *Critérios:* Executar 100% das suítes (`api`, `worker`, `ml`, `docs/contracts`, `loadtests`, `game` headless + export, `web` `node:test`), validar URL pública 24/7 + stack local Docker (`--scale worker=4`), registrar evidências reais nesta sprint e preparar PR `sprint/08-deploy-portfolio` → `main` (sem merge automático).
  - *Estimativa:* 1h 30m
