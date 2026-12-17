#!/bin/bash
# EXL3 conversion of ThinkingCap-Qwen3.8-27B (BF16) at 5.5bpw, matching the prod TelperionAI recipe
# (bits 5.5 / head 6 / mtp 4 / vision bf16 / mul1 / out_scales always / cal 250x2048). No AWQ pre-pass.
# Stops prod for the duration (GPU needed), restores prod on exit. Resumable: re-run with RESUME=1.
# Run detached: systemd-run --user --unit tc38-convert --collect bash <checkout>/configs/msi/thinkingcap38-exl3/convert-run.sh
#
# Required environment:
#   V       venv root (default: $HOME/qwen38-exl3-venv)
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
IN=$HOME/models/bottlecapai/ThinkingCap-Qwen3.8-27B
WORK=$HOME/models/bottlecapai/tc38-exl3-work
OUT=$HOME/models/bottlecapai/ThinkingCap-Qwen3.8-27B-EXL3-5.5bpw
V=${V:-$HOME/qwen38-exl3-venv}
LOG=$HOME/runs/tc38-convert.log

# Validate every required configuration BEFORE stopping production. A bad
# setting must not leave the lane down: check the input checkpoint and the
# tools we depend on, then stop services.
BRIDGE=${BRIDGE:?set BRIDGE to the bridge base URL of this box (e.g. http://<host>:8100)}

if [ ! -f "$IN/config.json" ]; then
  echo "no input checkpoint at $IN" >&2
  exit 1
fi
if [ ! -x "$V/bin/python" ]; then
  echo "no python at $V/bin/python (set V to the venv root, e.g. $HOME/qwen38-exl3-venv)" >&2
  exit 1
fi
if [ ! -f "$ROOT/configs/msi/thinkingcap38-exl3/convert.py" ]; then
  echo "missing $ROOT/configs/msi/thinkingcap38-exl3/convert.py (is this the full checkout?)" >&2
  exit 1
fi
if [ ! -f "$ROOT/configs/msi/switch-lane.sh" ]; then
  echo "missing $ROOT/configs/msi/switch-lane.sh (is this the full checkout?)" >&2
  exit 1
fi

mkdir -p "$HOME/runs"
exec >>"$LOG" 2>&1
echo "=== $(date -Is) convert start (RESUME=${RESUME:-0})"
restore() { echo "=== $(date -Is) restoring prod"; bash "$ROOT/configs/msi/switch-lane.sh" qwen38-exl3; echo "=== $(date -Is) done"; }
trap restore EXIT

n=$(ls "$IN"/*.safetensors 2>/dev/null | wc -l); echo "input shards: $n"; du -sh "$IN"
systemctl --user stop qwen38-exl3.service qwen38.service vllm.service 2>/dev/null; sleep 8
mkdir -p "$WORK" "$OUT"
extra=(); [ "${RESUME:-0}" = 1 ] && extra=(-r)
cd "$HOME"
"$V/bin/python" -u "$ROOT/configs/msi/thinkingcap38-exl3/convert.py" \
  -i "$IN" -w "$WORK" -o "$OUT" \
  -b 5.5 -hb 6 -mb 4 -vb 16 -cb mul1 --out_scales always -cr 250 -cc 2048 \
  -ss 8192 -d 0 "${extra[@]}"
rc=$?
echo "=== $(date -Is) convert exit rc=$rc"
if [ $rc -eq 0 ]; then
  du -sh "$OUT"; ls "$OUT" | head -20
  cp -n "$IN"/{chat_template.jinja,preprocessor_config.json,video_preprocessor_config.json,generation_config.json} "$OUT"/ 2>/dev/null
  python3 -c "import json;c=json.load(open('$OUT/config.json'));print('quant',c.get('quantization_config'));print('arch',c.get('architectures'))"
fi
