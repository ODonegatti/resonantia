"""Permite executar o pacote via `python -m resonantia_worker`."""

import sys

from resonantia_worker.main import main

if __name__ == "__main__":
    sys.exit(main())
