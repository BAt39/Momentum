#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BLOOD="$PWD/.toolchain/compiler/blood"
[[ -x "$BLOOD" ]] || { echo "Install the pinned local compiler as described in README.md." >&2; exit 1; }
[[ "$("$BLOOD" --version)" == "blood 0.0.30 "* ]] || { echo "Expected Blood 0.0.30" >&2; exit 1; }
# Blood rejects caches inside its checkout.
export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$(cd ../.. && pwd)/.momentum-lab-blood-cache}"
export BLOOD_TOOLCHAIN=local
mkdir -p bin
cd blood
"$BLOOD" --frozen check
"$BLOOD" --frozen test
"$BLOOD" --frozen lint
"$BLOOD" --frozen build momentum_lab.main -o ../bin/motion
"$BLOOD" --frozen build momentum_lab.envelopes.main -o ../bin/envelopes
