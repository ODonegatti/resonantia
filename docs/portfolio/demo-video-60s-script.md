# RESONANTIA — Roteiro do Vídeo Demo (60 Segundos · 1080p)

> **Formato alvo:** `1920×1080` (`16:9`, 30 fps, H.264 + AAC, `< 15 MB`)  
> **Trilha sonora:** `Epic Boss Battle` (*Juhani Junkala / SubspaceAudio*, CC0 1.0 Public Domain) — fade-in `0,5 s` e fade-out `1,5 s`.  
> **Vídeo gerado:** [`docs/portfolio/resonantia-demo-60s.mp4`](resonantia-demo-60s.mp4)

---

## Decupagem Frame-a-Frame (00:00 – 01:00)

| Tempo | Duração | Cena / Ação Real em Tela | Texto / Legenda na Tela (PT-BR / EN) |
| :---: | :---: | :--- | :--- |
| **00:00 – 00:04** | 4 s | Cartão de abertura sobre arena ativa em *Cathedral Minimalism* | **RESONANTIA** — *Arena de Combate Rítmico (Godot 4 WebGL2 + PyTorch + Spring Boot 3)* |
| **00:04 – 00:19** | 15 s | Gameplay real em *Epic Boss Battle* (`174 BPM`): Orfeu movendo/atacando no ritmo (`PERFECT` / `GREAT`), barras do HUD, janela de batida inferior e entrada do Boss **Serafim da Rosácea** no `DROP` | *Rede neural PyTorch (`1,49 MB`) analisa qualquer música em CPU e rege ondas, golpes e o Boss na batida.* |
| **00:19 – 00:34** | 15 s | Fluxo Full Stack local (`Nova Música`): envio de áudio `MP3` (`POST /api/tracks`), transição em tempo real via **SSE** (`Envio → Fila → Leitura → Pronta`), seguido de reenvio com **`SHA-256 CACHE HIT`** | *Java 21 + Redis Streams + Pool horizontal de Workers PyTorch (`--scale worker=4`) com dedup SHA-256.* |
| **00:34 – 00:49** | 15 s | Modal **`Desempenho`**: gráficos de escala horizontal (`1W → 2W → 4W`, `2,10×`), `200 VUs` dedup (`6,33 ms p95`), `300 VUs` rankings (`4,52 ms p95`, `45× 429`) e aba **PyTorch CPU** (`0,908` Beat F1, `472 ms` em 4T) | *Provas reais com k6: `6,33 ms` p95 em cache hit · `1.343 req/s` · `381×` tempo real em CPU.* |
| **00:49 – 00:56** | 7 s | Modal **`Setlist`** mostrando as **5 faixas CC0 oficiais** e placar ao vivo (`Redis ZSET` + `PostgreSQL 16`) sem login obrigatório | *2 modos: Site Público 24/7 (5 faixas CC0) e Full Stack Local com placar ao vivo.* |
| **00:56 – 01:00** | 4 s | Cartão final com links oficiais e stack resumida | **Jogue 24/7:** `odonegatti.github.io/resonantia` · **Código:** `github.com/ODonegatti/resonantia` |
