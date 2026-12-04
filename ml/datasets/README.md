# Datasets de Treinamento — RESONANTIA (`/ml/datasets`)

Os arquivos brutos (`ml/datasets/raw/`) e tensores pré-computados (`ml/datasets/processed/`) são ignorados pelo Git (`.gitignore`) para manter o repositório enxuto e respeitar licenças de redistribuição.

## 1. Estrutura de Diretórios

```text
ml/datasets/
├── raw/                        # Baixado/verificado por download_datasets.py (ignorado no Git)
│   ├── _archives/              # Pacotes compactados validados (.tar.gz / .zip)
│   ├── ballroom/               # Áudio UPF ISMIR 2004 + anotações .beats (CPJKU)
│   └── gtzan/                  # Áudio genres.tar.gz + anotações beats/ (gtzan_tempo_beat)
└── processed/                  # Gerado por prepare_dataset.py (ignorado no Git)
    ├── manifest.json           # Splits estratificados train/val/test + estatísticas
    ├── ballroom/*.pt           # Tensores Log-Mel [1, 80, T] + targets [3, T] + mask [3]
    ├── gtzan/*.pt
    └── synthetic/*.pt
```

## 2. Pipeline Reproduzível em Docker CPU

### Etapa A — Download e Verificação (`Ballroom` + `GTZAN Rhythm`)
```powershell
docker build --target train -t resonantia-ml:train ./ml
docker run --rm -v "${PWD}/ml/datasets:/app/datasets" resonantia-ml:train `
  -m resonantia_ml.data.download_datasets --raw-dir /app/datasets/raw
```
> **Fallback manual:** caso queira usar pacotes já baixados localmente, coloque `ballroom_data1.tar.gz`, `BallroomAnnotations-master.zip`, `genres.tar.gz` e `gtzan_tempo_beat-main.zip` em `ml/datasets/raw/_archives/` e execute novamente o comando acima (ou use `--verify-only` para inspecionar uma pasta já extraída).

### Etapa B — Splits Sem Vazamento e Pré-Computação Log-Mel
```powershell
docker run --rm -v "${PWD}/ml/datasets:/app/datasets" resonantia-ml:train `
  -m resonantia_ml.data.prepare_dataset `
  --raw-dir /app/datasets/raw `
  --output-dir /app/datasets/processed `
  --num-synthetic 240 `
  --seed 42
```

Cada arquivo `.pt` gerado contém apenas `torch.Tensor` e primitivos Python (compatível com `torch.load(..., weights_only=True)` no PyTorch 2.6+):
- `log_mel`: `float32 [1, 80, T]` (`22.05 kHz`, `n_fft=1024`, `hop_length=256`, `torch.log1p`)
- `targets`: `float32 [3, T]` com *target widening* `±2` frames `(1.0, 0.5, 0.25)` nas cabeças `(beat, downbeat, onset)`
- `mask`: `float32 [3]` (`has_beat`, `has_downbeat`, `has_onset`) para *masked BCEWithLogitsLoss*
- `beats_ms`, `downbeats_ms`, `onsets_ms`: timestamps exatos em ms para avaliação MIR `±70 ms`
