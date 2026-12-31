#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
P="${MOMENTUM_TEST_PYTHON:-.venv/bin/python}"
export PYTHONDONTWRITEBYTECODE=1
for t in tests/*_check.py; do
  echo "=== $(basename "$t") ==="
  "$P" "$t"
done
