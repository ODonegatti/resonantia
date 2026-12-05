# AGENTS.md — Diretrizes Arquiteturais e Regras de Engenharia do **RESONANTIA**

## 1. Visão Geral do Projeto
- **Nome:** `RESONANTIA`
- **Conceito:** Arena de combate rítmico em estética **Vitral Gótico Luminoso** (Godot 4 WebGL2 embebida em Web Shell), onde uma **rede neural própria em PyTorch (TCN leve)** analisa qualquer música (`MP3/WAV/OGG`) e gera batalhas determinísticas na batida — orquestrada por um **back-end poliglota escalável** em Java (Spring Boot 3), Redis, PostgreSQL 16 e suíte de testes de carga k6.
- **Horizonte:** 2 meses (8 semanas · 1–3h/dia · ~100–120h totais).
- **Prioridade #1:** **Terminar o projeto 100%** com qualidade de portfólio sênior.
- **Blueprint oficial:** [`docs/BLUEPRINT.md`](docs/BLUEPRINT.md)
- **Referência visual:** [`docs/design-refs/start-screen-concept.jpg`](docs/design-refs/start-screen-concept.jpg)
- **Sprint ativa:** [`docs/sprints/sprint-03.md`](docs/sprints/sprint-03.md)

---

## 2. Mapa do Monorepo
| Diretório | Responsabilidade | Stack |
| :--- | :--- | :--- |
| `/api` | API REST, ingestão de áudio, SHA-256 dedup, SSE de jobs, Redis Rate Limit & `ZSET` rankings, PostgreSQL + Flyway | Java 21, Spring Boot 3 |
| `/worker` | Pool horizontal de workers (`--scale worker=N`) consumindo Redis Streams, inferência PyTorch CPU e geração determinística de `EncounterChart JSON v1` | Python 3.12 (Docker), PyTorch, torchaudio |
| `/ml` | Preparação de dataset, arquitetura TCN, scripts de treino/validação, métricas reais (F1-Score, latência CPU) | Python, PyTorch, torchaudio |
| `/game` | Jogo de Arena de Combate Rítmico (Godot 4.7+ Compatibility / Single-Thread Web Export), shaders procedurais de vitral e playtests headless | Godot 4, GDScript estritamente tipado |
| `/web` | Web Shell (HTML5/CSS3/JS) na estética Vitral Gótico, upload/SSE, calibração de áudio, aba `BENCHMARKS` e modo demo estático 24/7 | HTML5, CSS3, ES6+, Nginx |
| `/loadtests` | Testes de carga reproduzíveis provando escalabilidade horizontal (1 vs 2 vs 4 workers, cache hit e concorrência) | k6 |
| `/docs` | Blueprint, contratos JSON, referências visuais e backlogs de sprints | Markdown, JSON Schema |

---

## 3. Padrões de Código por Camada
1. **Java (`/api`):**
   - Java 21+ com `record` para DTOs, `@RestControllerAdvice` para erros padronizados (RFC 7807 / ProblemDetail), queries paginadas/indexadas (**zero N+1**), migrations versionadas em `api/src/main/resources/db/migration/` (Flyway).
   - Nunca hardcodar credenciais; sempre ler de variáveis de ambiente / `.env`.
2. **Python (`/worker` e `/ml`):**
   - Type hints estritos em todas as funções públicas, configuração via env vars, logs estruturados com `worker_id` e `job_id`.
   - Inferência determinística (`torch.inference_mode()`, seeds fixas por `sha256` do áudio) e otimizada para **CPU** (modelo compacto ~1.5–3 MB).
3. **Godot 4 (`/game`):**
   - **GDScript estritamente tipado** (`var speed: float = 300.0`, retornos explícitos).
   - **Renderer:** `Compatibility` (WebGL2) + exportação **Single-Thread** para compatibilidade direta no navegador.
   - **Arte 100% procedural por código/shaders** (polígonos, shaders `CanvasItem` de vitral, glow, partículas e efeito de estilhaço de vidro na morte).
4. **Web Shell (`/web`):**
   - Detecção automática do modo **Online Estático (Demo CC0)** vs **Full Stack Local (Docker API)**: se `/api/health` falhar, o site continua 100% jogável com as músicas demo pré-processadas e a aba `BENCHMARKS`.

---

## 4. Regras de Ouro (Anti-Scope-Creep & Qualidade)
- **Teste obrigatório antes do commit:** toda feature/card entregue deve ter teste automatizado correspondente (`JUnit 5`, `pytest`, `Godot headless` ou script `k6`) executado com sucesso antes do commit/PR.
- **Conventional Commits:** `<tipo>(<escopo>): <descrição>` — escopos válidos: `api`, `worker`, `ml`, `game`, `web`, `loadtests`, `infra`, `docs`.
- **Travas rígidas de escopo do MVP (NÃO adicionar antes do MVP estar 100% publicado):**
  - Sem sistema de login/contas/JWT (usar `player_tag` + Rate Limit no Redis).
  - Sem sprites/animações desenhadas à mão, loja, inventário, árvore de skills ou mais de **3 entidades inimigas** (`Shard`, `Prisma` e `Serafim da Rosácea`).
  - Sem multiplayer em tempo real (competição via rankings determinísticos por música).
  - Nunca fabricar/simular resultados de benchmarks k6 ou F1-score do PyTorch: todas as métricas exibidas no site/README devem vir de execuções reais reproduzíveis.

---

## 5. Gerenciamento de Branches & Pull Requests
- **1 branch por Sprint:** não desenvolver novos cards diretamente na `main`. No início de cada sprint, criar uma nova branch dedicada a partir da `main` (ex.: `sprint/01-fundacao-spike`, `sprint/02-pytorch-tcn`).
- **Commits incrementais na branch:** cada card entregue e validado com testes deve ser commitado na branch da sprint ativa seguindo **Conventional Commits**.
- **Pull Request ao fim da Sprint:** ao concluir os cards da sprint, abrir a **Pull Request** da branch da sprint para a `main` para revisão completa do código, arquitetura e testes antes do merge.
- **Nunca fazer merge automático na `main`:** a criação, análise e aprovação/merge da PR são responsabilidades do autor do projeto ao final de cada sprint.
