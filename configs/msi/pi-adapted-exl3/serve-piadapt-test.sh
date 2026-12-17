#!/bin/bash
# EXPERIMENT launcher: base Qwen3.8-27B (unsloth UD-Q6_K GGUF) + harness-hub pi-adapted LoRA (F16 GGUF)
# on llama.cpp (~/llama.cpp-qwen38, sm_120). TEST port 8102. Text only, no MTP drafter.
# GPU exclusive: stop qwen38-exl3/qwen38/vllm first (the run-*.sh scripts do it).
# ARM unset ("toggle", Stage A): the LoRA is loaded but NOT applied; arms toggle it with
#   curl -X POST $BASE/lora-adapters -d '[{"id":0,"scale":1.0}]'   (0.0 = plain base model)
#   and thinking is per request: chat_template_kwargs {"enable_thinking": false}.
# ARM set (for clients that cannot send chat_template_kwargs, i.e. pi): fixed at start
#   lora = adapter applied + thinking off | base-nothink = thinking off | base-xhigh = template default (xhigh)
# Sampler pins = our Qwen3.8 teb recipe; clients override per request.
set -euo pipefail
CTX=${CTX:-65536}; KV=${KV:-q8_0}; PORT=${PORT:-8102}; NGL=${NGL:-99}
MODEL=${MODEL:-$HOME/models/unsloth/Qwen3.8-27B-GGUF/Qwen3.8-27B-UD-Q6_K.gguf}
LORA=${LORA:-$HOME/models/harness-hub/Qwen3.8-27B-pi-adapted-GGUF/Qwen3.8-27B-pi-lora-F16.gguf}
BIN=${BIN:-$HOME/llama.cpp-qwen38/build/bin/llama-server}
for f in "$BIN" "$MODEL" "$LORA"; do [ -e "$f" ] || { echo "error: missing $f" >&2; exit 1; }; done
NOTHINK='{"enable_thinking":false}'
case "${ARM:-toggle}" in
  toggle)       ARMARGS=(--lora "$LORA" --lora-init-without-apply) ;;
  lora)         ARMARGS=(--lora "$LORA" --chat-template-kwargs "$NOTHINK") ;;
  base-nothink) ARMARGS=(--chat-template-kwargs "$NOTHINK") ;;
  base-xhigh)   ARMARGS=(--reasoning auto) ;;
  *) echo "ARM must be lora|base-nothink|base-xhigh" >&2; exit 2 ;;
esac

exec "$BIN" \
  -m "$MODEL" "${ARMARGS[@]}" \
  --host 0.0.0.0 --port "$PORT" \
  --alias qwen3.8-27b-piadapt \
  -ngl "$NGL" -fa on -c "$CTX" -np 1 \
  -ctk "$KV" -ctv "$KV" \
  --cache-ram 8192 \
  --jinja --reasoning auto \
  --temp 0.6 --top-p 0.95 --top-k 20 --min-p 0.0 \
  --metrics \
  "$@"
