#!/usr/bin/env bash
# Bug 01/12/2026: ogni colonna cifrata con la chiave dei segreti deve stare nell'inventario unico
# crypto::SECRET_COLUMNS (rotazione, pulizia delle chiavi vecchie, azzeramento). Statico: non serve il core.
cd "$(dirname "$0")/.." && python -I -X utf8 qa/secret_columns_check.py
