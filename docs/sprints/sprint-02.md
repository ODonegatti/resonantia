# Sprint 2 — Motor Musical em PyTorch: Dataset, Treino TCN & Export TorchScript (Semana 2)

> **Meta da Sprint:** Construir o pipeline reproduzível de áudio (`torchaudio` 22.05 kHz / Log-Mel 80 bandas), treinar uma rede **Conv2D + Dilated TCN** compacta (~300K–500K parâmetros) em Docker CPU sobre **Ballroom + GTZAN Rhythm + gerador sintético**, exportar os pesos autocontidos em **TorchScript (`worker/models/resonantia_tcn_v1.pt`)** e publicar o relatório real de **F1-score (`±70 ms`) e latência CPU**.  
> **Orçamento estimado:** 14–16h (8 cards de ~1h30–2h30)  
> **Branch ativa:** `sprint/02-pytorch-tcn` (criada a partir da `main` pós-Sprint 1)  
> **Próximo card para a próxima sessão:** **Card #3 (`[ML/Data] #03 - Pipeline de Download, Splits Sem Vazamento e Pré-Computação (Ballroom + GTZAN Rhythm)`)**.

---

## Decisões Arquiteturais Definidas no Refinamento (`/grill-me`)

1. **Ambiente de Treinamento:** Docker CPU local em `/ml` (Python 3.12 + PyTorch/torchaudio CPU, 12 CPUs / 16 GB RAM), com espectrogramas Log-Mel pré-computados em `ml/datasets/processed/` para treino rápido e 100% reproduzível sem dependências externas.
2. **Composição do Dataset:** **Ballroom + GTZAN Rhythm (reais)** + **Gerador Sintético Determinístico** (splits estratificados `train/val/test` sem vazamento de faixas; métricas reportadas separadamente por dataset).
3. **Cabeças da Rede Neural:** Multi-head com **3 saídas frame-a-frame** (`beat_prob`, `downbeat_prob`, `onset_prob`), usando *target widening* (±1–2 frames) e *masked BCEWithLogitsLoss* por dataset (`has_beat`, `has_downbeat`, `has_onset`). Bandas `bass/mid/high` e seções (`CALM/BUILDUP/DROP/COOLDOWN`) permanecem extratores espectrais determinísticos em PyTorch (Sprint 3).
4. **Formato de Export (`/ml` → `/worker`):** **TorchScript (`torch.jit.script`)** salvo em `worker/models/resonantia_tcn_v1.pt` + sidecar `worker/models/resonantia_tcn_v1.meta.json` versionados no Git (~1,5–2,5 MB), garantindo zero duplicação da classe do modelo no `/worker` e entrada de duração variável `[B, 1, 80, T]`.
5. **Avaliação & Fronteira com Sprint 3:** Peak-picking adaptativo calibrado no split `val` + métrica padrão MIR (**F1-score `±70 ms`** em Ballroom, GTZAN e Sintético) + benchmark real de latência CPU para faixa de 3 min (1, 2 e 4 threads) em `ml/reports/`. A geração completa de `EncounterChart JSON v1` (eventos de inimigos/seções) e integração Redis Streams entram na Sprint 3.

---

## Backlog da Sprint 2

- **Card #1:** `[ML/Infra] #01 - Fundação do Pacote /ml, Dockerfile CPU e Extrator Log-Mel torchaudio` — **[CONCLUÍDO]**
  - *Critérios:* `ml/pyproject.toml`, `ml/Dockerfile` (stages `base`, `test`, `train`), `ml/src/data/audio_features.py` decodificando `WAV/MP3/OGG` para `22.05 kHz` mono normalizado + Log-Mel `80` bandas (`n_fft=1024`, `hop_length=256`, `~11.6 ms/frame`) consistente com o Blueprint e `/worker` + testes `pytest` passando.
  - *Estimativa:* 1h 30m

- **Card #2:** `[ML/Data] #02 - Gerador Sintético Determinístico com Ground-Truth Exato em ms` — **[CONCLUÍDO]**
  - *Critérios:* `ml/src/data/synthetic_generator.py` gerando faixas multi-timbre (kick, snare, hi-hat, bass, acordes/arpejos) em BPMs variados (`70–175 BPM`), compassos `3/4` e `4/4` e variações dinâmicas, emitindo ground-truth exato em ms de `beats`, `downbeats` e `onsets` a partir de seed fixa + testes `pytest` passando.
  - *Estimativa:* 1h 30m

- **Card #3:** `[ML/Data] #03 - Pipeline de Download, Splits Sem Vazamento e Pré-Computação (Ballroom + GTZAN Rhythm)` — **[PENDENTE]**
  - *Critérios:* Scripts reproduzíveis em `ml/src/data/download_datasets.py` e `ml/src/data/prepare_dataset.py` baixando/verificando Ballroom e GTZAN Rhythm (áudio + anotações de `beat`/`downbeat`), gerando `manifest.json` com splits `train/val/test` estratificados por faixa/gênero e pré-computando tensores Log-Mel + alvos com *target widening* e máscaras em `ml/datasets/processed/` + testes `pytest` passando.
  - *Estimativa:* 2h

- **Card #4:** `[ML/Model] #04 - Arquitetura Conv2D Frontend + Dilated TCN Multi-Head em PyTorch` — **[PENDENTE]**
  - *Critérios:* `ml/src/models/tcn.py` implementando `ResonantiaTCN` (~300K–480K parâmetros, entrada `[B, 1, 80, T]`, saída `[B, 3, T]` para `beat/downbeat/onset`, campo receptivo >= 12s via dilatações `1..512`), 100% compatível com `torch.jit.script` para durações arbitrárias e validação de tamanho/parâmetros + testes `pytest` passando.
  - *Estimativa:* 2h

- **Card #5:** `[ML/Train] #05 - Pipeline de Treino Determinístico, Masked Loss e Data Augmentation` — **[PENDENTE]**
  - *Critérios:* `ml/src/training/losses.py` (masked `BCEWithLogitsLoss` com `pos_weight`), `ml/src/training/dataset.py` (crops aleatórios de 10–12s + SpecAugment/gain) e `ml/src/training/train.py` (seeds fixas, `AdamW` + `CosineAnnealingLR`, gradient clipping, early stopping e salvamento do melhor checkpoint em `ml/checkpoints/`) + smoke test de treino em `pytest`.
  - *Estimativa:* 2h

- **Card #6:** `[ML/Eval] #06 - Peak-Picking Adaptativo, Métrica MIR F1 (±70 ms) e Benchmark de Latência CPU` — **[PENDENTE]**
  - *Critérios:* `ml/src/eval/postprocess.py` (peak-picking com suavização, limiar calibrável e janela refratária), `ml/src/eval/metrics.py` (Precision/Recall/F1 padrão MIR `±70 ms` para `beat`, `downbeat` e `onset`) e `ml/src/eval/benchmark.py` (latência real em CPU para áudio de 3 min com 1, 2 e 4 threads) + testes `pytest` passando.
  - *Estimativa:* 2h

- **Card #7:** `[ML/Release] #07 - Treino Completo em CPU, Export TorchScript (.pt) e Smoke Load no /worker` — **[PENDENTE]**
  - *Critérios:* Execução real do treino nos datasets preparados (Ballroom + GTZAN Rhythm + Sintético), calibração de thresholds no split `val`, avaliação no split `test`, export `torch.jit.script` para `worker/models/resonantia_tcn_v1.pt` + `worker/models/resonantia_tcn_v1.meta.json`, teste de paridade numérica eager vs TorchScript (`max_abs_diff < 1e-5`) e teste no `/worker` carregando e inferindo o `.pt` real.
  - *Estimativa:* 2h 30m

- **Card #8:** `[Review] #08 - Relatório Real de Métricas (ml/reports/) e Fechamento da Sprint 2` — **[PENDENTE]**
  - *Critérios:* Gerar `ml/reports/tcn_v1_eval.json` e `ml/reports/tcn_v1_report.md` com métricas reais por dataset (Ballroom, GTZAN, Sintético), latência CPU e contagem de parâmetros; conferir todas as suítes do monorepo (`ml`, `worker`, `docs/contracts`, `api`, `game`), atualizar `docs/sprints/sprint-02.md` e abrir PR `sprint/02-pytorch-tcn` → `main`.
  - *Estimativa:* 1h 30m
