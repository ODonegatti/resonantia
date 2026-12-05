# Relatório Oficial de Avaliação — `resonantia_tcn_v1`

> **Gerado a partir de artefatos reais em:** `2026-12-05T02:42:59+00:00`  
> **Modelo TorchScript:** `worker/models/resonantia_tcn_v1.pt` (`1.4943 MB` · `358,979` parâmetros)  
> **Runtime:** PyTorch `2.6.0+cpu` / torchaudio `2.6.0+cpu` (`CPU`)  
> **Fonte de verdade:** `worker/models/resonantia_tcn_v1.meta.json` (`SHA-256: 38afda28f0a0677a...`)

---

## 1. Resumo Executivo & Aderência às Metas do Blueprint

| Critério (Blueprint / Sprint 2) | Meta | Resultado Real | Status |
| :--- | :--- | :--- | :---: |
| **Contagem de Parâmetros** | 300,000 - 500,000 params | **358,979** (100% treináveis) | PASS |
| **Tamanho do Peso TorchScript (`.pt`)** | <= 3.0 MB (meta Blueprint ~1.5 - 3.0 MB) | **1.4943 MB** (`1,566,855 B`) | PASS |
| **Campo Receptivo Temporal** | >= 12.0 s | **23.84 s** (`2,053` frames) | PASS |
| **Paridade Numérica Eager vs TorchScript** | max_abs_diff < 1e-5 | logits `0.0e+00` / proba `0.0e+00` | PASS |
| **Latência CPU (faixa de 3 min end-to-end)** | <= 3000 ms end-to-end para faixa de 3 min em CPU | **472.1 ms** (4T) a **1071.1 ms** (1T) | PASS |
| **Integridade do Artefato (`.pt` vs `.meta.json`)** | SHA-256 verificado em disco | Verificado (`SHA-256` idêntico) | PASS |

### Destaques no Split de Teste (`test`, tolerância MIR `±70 ms`)

- **Ballroom** (`69` faixas): **Beat** Macro F1 `0.9159` (MAE `9.77 ms`) · **Downbeat** Macro F1 `0.7307` (MAE `9.99 ms`).
- **GTZAN Rhythm** (`101` faixas): **Beat** Macro F1 `0.8206` (MAE `12.62 ms`) · **Downbeat** Macro F1 `0.5337` (MAE `12.79 ms`).
- **Sintético** (`21` faixas): **Beat** Macro F1 `0.9869` (MAE `1.95 ms`) · **Downbeat** Macro F1 `0.9463` (MAE `2.06 ms`) · **Onset** Macro F1 `0.9990` (MAE `2.25 ms`).
- **Latência CPU (3 min / `15,504` frames):** `1071.1 ms` (1T · `168.1x` RT) → `662.9 ms` (2T · `271.5x` RT) → `472.1 ms` (4T · `381.3x` RT).

---

## 2. Arquitetura, Features Log-Mel & Artefato TorchScript

| Propriedade | Configuração / Valor |
| :--- | :--- |
| **Arquitetura** | `ResonantiaTCN` (Conv2D Frontend + Dilated TCN Multi-Head) |
| **Entrada → Saída** | `[B, 1, 80, T]` → `[B, 3, T]` (`beat, downbeat, onset`) |
| **Frontend Conv2D** | Canais `[16, 24, 32]` (redução frequencial `80 → 1`) |
| **Backbone Dilated TCN** | `64` canais, kernel `3`, dilatações `[1, 2, 4, 8, 16, 32, 64, 128, 256, 512]`, dropout `0.15` |
| **Cabeças Multi-Head** | Hidden `32` canais, bias inicial `-2.2` |
| **Extrator Log-Mel (`torchaudio`)** | `22050 Hz` mono, `n_fft=1024`, `hop_length=256` (`11.61 ms/frame`), `80` bandas Mel, RMS alvo `0.1` |
| **Paridade Eager vs TorchScript** | Testada em `T ∈ [64, 257, 1024, 15504]` (tol `1e-05`): `max_diff_logits=0.0e+00`, `max_diff_proba=0.0e+00` |
| **SHA-256 do `.pt`** | `38afda28f0a0677a913bccf6e9522b735790ec22fcdd36f947ca12f0ad5784e1` |

---

## 3. Composição do Dataset & Integridade dos Splits

Splits estratificados `80% / 10% / 10%` (`train / val / test`) construídos com agrupamento anti-vazamento (deduplicação exata por SHA-256 + detecção de *near-duplicates* por similaridade cosseno de espectrograma médio) e supervisão mascarada por dataset:

| Dataset | `train` | `val` | `test` | Total | Duração | Gêneros | Cabeças Supervisionadas |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **Ballroom** | 560 | 69 | 69 | **698** | 363.9 min | 10 | `beat`, `downbeat` |
| **GTZAN Rhythm** | 786 | 97 | 101 | **984** | 492.4 min | 10 | `beat`, `downbeat` |
| **Sintético** | 193 | 26 | 21 | **240** | 80.0 min | 6 | `beat`, `downbeat`, `onset` |
| **Total** | **1539** | **192** | **191** | **1922** | **936.3 min** | — | Masked BCE por faixa |

- **Faixas descartadas na preparação:** `15` faixas removidas antes do split (`decode_error`: 1, `duplicate_sha256`: 14), eliminando vazamento de duplicatas e arquivos corrompidos conhecidos do GTZAN.

---

## 4. Convergência do Treinamento em Docker CPU

- **Configuração:** `AdamW` (`lr=0.002`, `weight_decay=0.0001`), `CosineAnnealingLR` (`min_lr=1e-05`), `batch_size=16`, crops aleatórios de `1024` frames (`~11,9 s`), `grad_clip=1.0`, `seed=42`, `8` threads CPU, `pos_weight=[5.0, 12.0, 3.0]` (`beat/downbeat/onset`) + SpecAugment/ganho.
- **Melhor checkpoint:** época **22** / `24` com `val_loss = 0.259526`.
- **Tempo real de treino em CPU:** **28.78 min** (`1727.1 s` totais · média de `72.0 s/época` · `val_loss` evoluiu de `0.3563` → `0.259526`).

| Época | LR | `train_loss` | `val_loss` | Val Ballroom | Val GTZAN | Val Sintético | Duração |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| 1 | `2.00e-03` | 0.4409 | **0.3563** | 0.3481 | 0.3895 | 0.2616 | 92.2 s |
| 5 | `1.87e-03` | 0.3237 | **0.3021** | 0.2671 | 0.3572 | 0.1968 | 72.1 s |
| 10 | `1.39e-03` | 0.2927 | **0.2786** | 0.2393 | 0.3349 | 0.1780 | 70.5 s |
| 15 | `7.47e-04` | 0.2780 | **0.2638** | 0.2237 | 0.3179 | 0.1707 | 72.7 s |
| 20 | `2.16e-04` | 0.2677 | **0.2622** | 0.2191 | 0.3189 | 0.1676 | 70.3 s |
| 22 **(best)** | `8.57e-05` | 0.2720 | **0.2595** | 0.2168 | 0.3151 | 0.1680 | 70.8 s |
| 24 | `1.85e-05` | 0.2646 | **0.2603** | 0.2165 | 0.3170 | 0.1674 | 69.1 s |

---

## 5. Calibração de Thresholds (`val`) & Avaliação Oficial MIR (`±70 ms`)

Os limiares de *peak-picking* adaptativo foram calibrados **exclusivamente no split `val`** maximizando `dataset_macro_f1` (média igualitária entre datasets para evitar dominância de tamanho de corpus) e congelados para a avaliação final do modelo TorchScript no split `test`:

| Cabeça | Threshold Calibrado (`val`) | Janela Refratária (`min_distance_ms`) | `val` Dataset-Macro F1 | `test` Dataset-Macro F1 |
| :--- | :---: | :---: | :---: | :---: |
| **Beat** (`beat`) | `0.46` | `250 ms` | 0.9194 | **0.9078** |
| **Downbeat** (`downbeat`) | `0.58` | `600 ms` | 0.7603 | **0.7369** |
| **Onset** (`onset`) | `0.60` | `50 ms` | 1.0000 | **0.9990** |

### 5.1. Métricas Reais no Split `test` por Dataset (Tolerância `±70 ms`)

| Dataset | Cabeça | Faixas | Macro P | Macro R | **Macro F1** | Micro F1 | MAE (ms) | TP / FP / FN |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Ballroom** | Beat | 69 | 0.9005 | 0.9422 | **0.9159** | 0.9244 | 9.77 ms | `4188` / `445` / `240` |
| **Ballroom** | Downbeat | 69 | 0.6757 | 0.8263 | **0.7307** | 0.7265 | 9.99 ms | `992` / `523` / `224` |
| **GTZAN Rhythm** | Beat | 101 | 0.8380 | 0.8388 | **0.8206** | 0.8447 | 12.62 ms | `5342` / `877` / `1087` |
| **GTZAN Rhythm** | Downbeat | 100 | 0.4927 | 0.6469 | **0.5337** | 0.5519 | 12.79 ms | `997` / `990` / `629` |
| **Sintético** | Beat | 21 | 0.9760 | 1.0000 | **0.9869** | 0.9906 | 1.95 ms | `793` / `15` / `0` |
| **Sintético** | Downbeat | 21 | 0.9194 | 0.9877 | **0.9463** | 0.9442 | 2.06 ms | `220` / `23` / `3` |
| **Sintético** | Onset | 21 | 0.9980 | 1.0000 | **0.9990** | 0.9991 | 2.25 ms | `2350` / `4` / `0` |

### 5.2. Comparativo `val` vs `test` (Verificação de Generalização)

| Dataset | Cabeça | `val` Macro F1 | `test` Macro F1 | Δ (`test - val`) |
| :--- | :--- | :---: | :---: | :---: |
| Ballroom | Beat | 0.9261 | **0.9159** | `-0.0102` |
| Ballroom | Downbeat | 0.7527 | **0.7307** | `-0.0220` |
| GTZAN Rhythm | Beat | 0.8390 | **0.8206** | `-0.0183` |
| GTZAN Rhythm | Downbeat | 0.5727 | **0.5337** | `-0.0390` |
| Sintético | Beat | 0.9932 | **0.9869** | `-0.0063` |
| Sintético | Downbeat | 0.9555 | **0.9463** | `-0.0092` |
| Sintético | Onset | 1.0000 | **0.9990** | `-0.0010` |

---

## 6. Benchmark Real de Latência CPU (Faixa de 3 min · TorchScript)

- **Ambiente medido:** `Linux-6.18.58.1-microsoft-standard-WSL2-x86_64-with-glibc2.41` · `12` vCPUs · PyTorch `2.6.0+cpu` · áudio de `180 s` (`3,969,000` amostras · `15,504` frames Log-Mel).
- **Protocolo:** `2` rodadas de warmup + `5` rodadas medidas por configuração em `torch.inference_mode()`.

| Threads CPU | Log-Mel (mean) | Inferência TCN (mean / p95) | Peak-Picking (mean) | **End-to-End (mean / p95)** | Speedup (E2E) | Fator Tempo Real |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **1T** | 191.9 ms | 822.2 / 831.2 ms | 57.0 ms | **1071.1 / 1083.4 ms** | `1.00x` | **168.05x** |
| **2T** | 119.6 ms | 483.8 / 503.2 ms | 59.6 ms | **662.9 / 681.2 ms** | `1.62x` | **271.52x** |
| **4T** | 91.3 ms | 322.8 / 346.9 ms | 58.0 ms | **472.1 / 491.5 ms** | `2.27x` | **381.31x** |

> **Recomendação operacional para a Sprint 3 / k6 (`--scale worker=4`):** manter `TORCH_NUM_THREADS=2` por réplica (já configurado como padrão no `docker-compose.yml`). Com 2 threads, cada worker analisa 3 minutos de áudio em **~0.66 s** (`271.5x` tempo real) enquanto 4 workers paralelos utilizam 8 threads de 12 vCPUs sem contenção severa de CPU.

---

## 7. Análise Crítica, Limitações Conhecidas & Fronteira com a Sprint 3

1. **Tracking de Beat sólido em áudio real e sintético:** no `test`, o modelo compacto de `358,979` parâmetros atingiu **0.9159 Macro F1** no Ballroom (MAE `9.77 ms`, menor que 1 frame de `11.61 ms`) e **0.8206 Macro F1** no GTZAN Rhythm (10 gêneros heterogêneos, incluindo jazz/classical/blues sem bateria regular), com queda pequena e saudável entre `val` e `test`.
2. **Downbeat em GTZAN (`0.5337` Macro F1) sem pós-processamento DBN:** `downbeat` exige inferência harmônica/métrica de longo prazo e no GTZAN (que mistura rubato, compassos ambíguos e trechos de 30 s) um *peak-picker* local produz falsos positivos de fase (`P=0.4927`, `R=0.6469`). Para o gameplay do **RESONANTIA**, o pulso principal (`beat`) e as transições energéticas (`bass/mid/high` + seções) conduzem o combate com precisão sub-frame, enquanto um pós-processador de grade métrica/DBN leve fica registrado como melhoria futura pós-MVP.
3. **Cobertura de `onset`:** Ballroom e GTZAN Rhythm possuem anotações de `beat` e `downbeat`, mas não de `onset` — por isso a cabeça `onset` foi treinada com perda mascarada sobre o gerador sintético (`0.9990` Macro F1 no `test`, MAE `2.25 ms`). Na Sprint 3, combinaremos a probabilidade `onset_prob` da TCN com fluxo espectral determinístico das bandas `bass/mid/high` para garantir disparos responsivos dos inimigos `Prisma` em qualquer música real.
4. **Fronteira oficial Sprint 2 → Sprint 3:** esta sprint entrega o motor neural validado (`worker/models/resonantia_tcn_v1.pt` + `worker/models/resonantia_tcn_v1.meta.json`) e estes relatórios auditáveis. A decodificação completa no `/worker`, extração determinística de bandas `bass/mid/high` e seções (`CALM/BUILDUP/DROP/COOLDOWN`), geração do `EncounterChart JSON v1` com seed derivada do `SHA-256` e integração Redis Streams + retry/DLQ pertencem à **Sprint 3**.

---

## 8. Reprodutibilidade (Comandos Docker CPU)

```powershell
# 1. Build da imagem de treino/avaliação
docker build --target train -t resonantia-ml:train ./ml

# 2. Preparação de datasets + splits estratificados sem vazamento
docker run --rm -v "${PWD}/ml/datasets:/app/datasets" resonantia-ml:train -m resonantia_ml.data.prepare_dataset --raw-root /app/datasets/raw --output-dir /app/datasets/processed

# 3. Treino determinístico em CPU (24 épocas)
docker run --rm -v "${PWD}/ml/datasets:/app/datasets:ro" -v "${PWD}/ml/checkpoints:/app/checkpoints" resonantia-ml:train -m resonantia_ml.training.train --manifest /app/datasets/processed/manifest.json --checkpoint-dir /app/checkpoints --run-name tcn_v1 --epochs 24 --num-threads 8

# 4. Calibração no val, export TorchScript (.pt + .meta.json), avaliação test e benchmark CPU
docker run --rm -v "${PWD}/ml/datasets:/app/datasets:ro" -v "${PWD}/ml/checkpoints:/app/checkpoints:ro" -v "${PWD}/worker/models:/repo/worker/models" resonantia-ml:train -m resonantia_ml.eval.release --checkpoint /app/checkpoints/tcn_v1_best.pt --manifest /app/datasets/processed/manifest.json --output-pt /repo/worker/models/resonantia_tcn_v1.pt --output-meta /repo/worker/models/resonantia_tcn_v1.meta.json

# 5. Geração destes relatórios auditáveis (JSON + Markdown)
docker run --rm -v "${PWD}/worker/models:/repo/worker/models:ro" -v "${PWD}/ml/checkpoints:/repo/ml/checkpoints:ro" -v "${PWD}/ml/datasets/processed:/repo/ml/datasets/processed:ro" -v "${PWD}/ml/reports:/repo/ml/reports" resonantia-ml:train -m resonantia_ml.eval.report --meta /repo/worker/models/resonantia_tcn_v1.meta.json --model-pt /repo/worker/models/resonantia_tcn_v1.pt --history /repo/ml/checkpoints/tcn_v1_history.json --manifest /repo/ml/datasets/processed/manifest.json --output-json /repo/ml/reports/tcn_v1_eval.json --output-md /repo/ml/reports/tcn_v1_report.md
```
