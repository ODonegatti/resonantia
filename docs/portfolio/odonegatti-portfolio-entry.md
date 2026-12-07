# RESONANTIA — Entrada Oficial para Portfólio (`ODonegatti.github.io`)

> **Uso:** Conteúdo pronto em **Português (PT-BR)** e **Inglês (EN)** com métricas 100% verificadas em [`web/assets/benchmarks/benchmarks.v1.json`](../../web/assets/benchmarks/benchmarks.v1.json) e links reais para publicação direta no site de portfólio `ODonegatti.github.io`.

---

## 1. Links Oficiais do Projeto

- **Demo Jogável 24/7 (GitHub Pages):** `https://odonegatti.github.io/resonantia/`
- **Repositório GitHub:** `https://github.com/ODonegatti/resonantia`
- **Relatório de Carga k6:** `https://github.com/ODonegatti/resonantia/blob/main/loadtests/results/BENCHMARK_REPORT.md`
- **Vídeo Demo (60s):** [`https://github.com/ODonegatti/resonantia/blob/main/docs/portfolio/resonantia-demo-60s.mp4`](https://github.com/ODonegatti/resonantia/blob/main/docs/portfolio/resonantia-demo-60s.mp4)

---

## 2. Copy Estruturada (PT-BR)

### Título & Subtítulo
**RESONANTIA**  
*Arena de Combate Rítmico em Vitral Gótico — Godot 4 WebGL2, PyTorch CPU & Back-End Java 21 Escalável*

### Resumo de Impacto (Card / Destaque)
Transforma qualquer música (`MP3/WAV/OGG`) em uma batalha rítmica determinística no navegador. Uma rede neural própria em PyTorch (`1,49 MB`, `358.979` parâmetros) roda 100% em CPU (`472 ms` para 3 min de áudio) orquestrada por **Spring Boot 3 (Java 21)**, **Redis Streams / ZSET**, **PostgreSQL 16** e provada em testes reais com **k6**.

### Pilares & Resultados Medidos
- **IA Musical Própria em CPU (`PyTorch`):** Macro-F1 `0,908` em batidas (`±70 ms`) e `0,999` em ataques (*onsets*), processando uma faixa de 3 minutos em **`472,1 ms`** (`381×` tempo real com 4 threads).
- **Escala Horizontal (`1 → 4 Workers`):** Rajada de 12 músicas MP3 de 120s caiu de `9,87 s` (`72,95 faixas/min`) para `4,70 s` (`153,19 faixas/min`, speedup de **`2,10×`**) com balanceamento exato `3+3+3+3` via Redis Streams e `0` mensagens em DLQ.
- **Deduplicação SHA-256 (`200 VUs`):** `6.088` uploads concorrentes respondidos em **`6,33 ms p95`** (`100%` cache hit, `0` jobs duplicados no PostgreSQL).
- **Rankings & Proteção (`300 VUs`):** `37.873` requisições (`1.343 req/s`), leitura em Redis `ZSET` a **`4,52 ms p95`**, com `30× 201 Created` e `45× 429 Too Many Requests` (RFC 7807 + `Retry-After`) sob Rate Limit ativo.
- **Experiência Dual:** Site estático 24/7 em Godot 4 WebGL2 (`resonantia.pck` de `1,10 MB`) com 5 faixas CC0 + fallback automático, ou Stack Full-Stack local com sanitização **CDR (`ffmpeg`)**, **SSE** e painel de **Curadoria Admin**.

### Tags / Stack
`Java 21` · `Spring Boot 3` · `PostgreSQL 16` · `Redis 7` · `Python 3.12` · `PyTorch` · `Godot 4 WebGL2` · `k6` · `Docker` · `GitHub Actions`

---

## 3. Copy Estruturada (EN — Recrutadores Internacionais)

### Title & Tagline
**RESONANTIA**  
*Gothic Stained-Glass Rhythm Combat Arena — Godot 4 WebGL2, Custom CPU PyTorch TCN & Horizontally Scaled Java 21 Back-End*

### Summary
Playable directly in the browser 24/7 or self-hosted via Docker Compose. A custom compact PyTorch Temporal Convolutional Network (`1.49 MB`, `358,979` parameters) analyzes any audio track on CPU (`472 ms` per 3-minute song) and generates deterministic combat charts orchestrated by **Spring Boot 3 (Java 21)**, **Redis Streams & ZSETs**, **PostgreSQL 16**, **FFmpeg CDR sanitization**, and **k6** load verification.

### Verified Benchmarks
- **Horizontal Scaling (`k6`):** 12 concurrent 120s MP3 tracks scaled from `9.87 s` (1 worker) to `4.70 s` (4 workers — **`2.10×` speedup**, `153.19 tracks/min`, even `3+3+3+3` split, `0` DLQ).
- **SHA-256 Deduplication (`200 VUs`):** `6,088` concurrent duplicate uploads served at **`6.33 ms p95`** (`100%` cache hit, `0` duplicate DB jobs).
- **Leaderboard & Rate Limiting (`300 VUs`):** `37,873` requests (`1,343 req/s`), Redis `ZSET` reads at **`4.52 ms p95`**, verified `201 Created` writes alongside `429 Too Many Requests` RFC 7807 enforcement.
- **Custom Neural Net (`PyTorch`):** `0.908` Beat Macro-F1 / `0.999` Onset Macro-F1, `381×` faster than real-time on 4 CPU threads.

---

## 4. Snippet HTML Pronto para Card de Portfólio (`ODonegatti.github.io`)

```html
<article class="project-card" data-project="resonantia">
  <img
    src="https://odonegatti.github.io/resonantia/assets/og-preview.jpg"
    alt="RESONANTIA — Arena de Combate Rítmico em Vitral Gótico"
    loading="lazy"
  />
  <div class="project-card-body">
    <h3>RESONANTIA</h3>
    <p>
      Arena de combate rítmico em Godot 4 WebGL2 onde uma rede neural própria em PyTorch (1,49 MB)
      analisa músicas em CPU e gera batalhas determinísticas — com API Java 21, Redis Streams/ZSET,
      PostgreSQL 16 e provas reais de carga k6 (6,33 ms p95 em 200 VUs · 1.343 req/s).
    </p>
    <ul class="project-tags">
      <li>Java 21 / Spring Boot 3</li>
      <li>PyTorch CPU</li>
      <li>Redis &amp; PostgreSQL 16</li>
      <li>Godot 4 WebGL2</li>
      <li>k6 Load Tests</li>
    </ul>
    <div class="project-links">
      <a href="https://odonegatti.github.io/resonantia/" target="_blank" rel="noopener">Jogar Demo 24/7</a>
      <a href="https://github.com/ODonegatti/resonantia" target="_blank" rel="noopener">Código &amp; Benchmarks</a>
    </div>
  </div>
</article>
```
