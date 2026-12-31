#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ ! -d ./Momentum.app ]; then
  echo "Build Momentum first: ./build-macos.sh"
  exit 1
fi
# The app starts the local server and authenticates using its private key.
open ./Momentum.app
