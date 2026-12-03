# Datasets de Treinamento — RESONANTIA (`/ml/datasets`)

Os arquivos brutos de áudio (`ml/datasets/raw/` e `ml/datasets/processed/`) são ignorados pelo Git (`.gitignore`) para manter o repositório leve e respeitar licenças de redistribuição.

Na **Sprint 2**, adicionaremos aqui os scripts reproduzíveis para:
1. Baixar e organizar datasets abertos de MIR (Onset / Beat Tracking, ex: Ballroom / GTZAN Rhythm);
2. Gerar exemplos sintéticos determinísticos com ground-truth exato em milissegundos (para data augmentation e testes unitários do modelo TCN em PyTorch).
