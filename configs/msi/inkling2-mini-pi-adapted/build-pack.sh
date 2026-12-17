#!/bin/bash
# Inkling 2 Mini pi-adapted as a Basalt pack: download the official release and the adapter, merge the
# adapter into a copy of the release (merge-lora.py), convert the copy with Basalt's converter.
# Does not use the GPU. Production stays up. Needs about 60 GB of disk in ~/inkling-pi and ~/basalt-0.5.7/models.
# Run from the checkout (the caller expands $PWD; a transient unit starts in the home directory):
#   systemd-run --user --unit inkling-pi-pack --collect bash -c "bash '$PWD/configs/msi/inkling2-mini-pi-adapted/build-pack.sh' > ~/inkling-pi-pack.log 2>&1"
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
S=$(cd "$(dirname "$0")" && pwd)
B=${BASALT_HOME:-$HOME/basalt-0.5.7}
D=${WORK:-$HOME/inkling-pi}
OUT=${PACK_OUT:-$B/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt}
PY=$B/.venv/bin/python

[ -x "$PY" ] || { echo "no Basalt Python environment in $B (run ../inkling2-mini-basalt/build-057.sh)"; exit 1; }
[ ! -e "$OUT" ] || { echo "$OUT is there already"; exit 1; }
mkdir -p "$D"
# A new merge directory for each run: merge-lora.py refuses one that is not empty. The downloads are used again.
MERGED=$(mktemp -d "$D/merged-XXXXXX"); trap 'rm -rf "$MERGED"' EXIT
hf download harness-hub/Inkling-2-Mini-pi-adapted --include "vllm/*" --local-dir "$D/adapter"
hf download thinkingmachines/Inkling-2-Mini --local-dir "$D/base"
echo "=== $(date -Is) merge"
"$PY" "$S/merge-lora.py" "$D/base" "$D/adapter/vllm" "$MERGED"
echo "=== $(date -Is) convert ($(git -C "$B" describe --tags --always))"
cd "$B"
"$PY" tools/convert/convert.py --checkpoint "$MERGED" --out "$OUT"
sha256sum "$OUT"
echo "=== $(date -Is) done"
