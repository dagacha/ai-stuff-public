#!/bin/bash
# Canary launcher: Qwen3.8-27B + pi-adapted LoRA merged, EXL3 5.5bpw (own conversion) on the prod EXL3 kit.
# Same kit/venv/flags as prod (MTP draft head, vision, 262K NVFP4 KV); only MODEL_PATH, served name, port 8102.
# Thinking must be OFF for this model: clients send enable_thinking=false (pi --thinking off does).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ARM_ENV=${ARM_ENV:-$ROOT/configs/msi/qwen38-exl3-canary/55-mtp-262k-vision.env}
KIT=${QWEN38_EXL3_KIT:?set QWEN38_EXL3_KIT to the deployment-kit checkout}
if grep -q $'\r' "$ARM_ENV"; then echo "error: $ARM_ENV has CR line endings" >&2; exit 1; fi
# shellcheck disable=SC1090
source "$ARM_ENV"
PYTHON="$VENV_DIR/bin/python"
SERVER="$KIT/tools/serve_openai.py"
MODEL_PATH=${MODEL_PATH:-$HOME/models/harness-hub/Qwen3.8-27B-pi-adapted-EXL3-5.5bpw-candidate}
for f in "$PYTHON" "$SERVER" "$MODEL_PATH/config.json"; do [[ -e "$f" ]] || { echo "missing $f" >&2; exit 1; }; done
export MAX_JOBS
cd "$KIT"
exec "$PYTHON" -u "$SERVER" \
  --model "$MODEL_PATH" \
  --served_model_name qwen3.8-27b-pi-adapted-exl3-5.5bpw \
  --host 0.0.0.0 --port "${PORT_OVERRIDE:-8102}" \
  --cache_size "$CONTEXT_SIZE" \
  --grid_size "$GPU_MEM_GB" \
  --cache_quant "$CACHE_QUANT" \
  --draft_model mtp \
  --vision \
  "$@"
