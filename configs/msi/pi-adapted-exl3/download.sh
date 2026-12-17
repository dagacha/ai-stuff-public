#!/bin/bash
# Download base Qwen3.8-27B GGUF (unsloth UD-Q6_K, 22.0 GB) + the pi-adapted LoRA GGUF (F16, 319 MB) to ext4.
# Resumable: restart the unit.
#   systemd-run --user --unit piadapt-dl --collect bash <checkout>/configs/msi/pi-adapted-exl3/download.sh
set -uo pipefail
export PATH="$HOME/.local/bin:$PATH"
LOG="$HOME/runs/piadapt-dl.log"
B="$HOME/models/unsloth/Qwen3.8-27B-GGUF"; L="$HOME/models/harness-hub/Qwen3.8-27B-pi-adapted-GGUF"
mkdir -p "$B" "$L"; exec >>"$LOG" 2>&1
echo "=== $(date -Is) download start"
for r in unsloth/Qwen3.8-27B-GGUF harness-hub/Qwen3.8-27B-pi-adapted-GGUF harness-hub/Qwen3.8-27B-pi-adapted; do
  echo "$r sha=$(curl -s -m 20 https://huggingface.co/api/models/$r | grep -o '"sha":"[0-9a-f]*"' | head -1)"
done
hf download harness-hub/Qwen3.8-27B-pi-adapted-GGUF Qwen3.8-27B-pi-lora-F16.gguf README.md --local-dir "$L"; rc=$?; echo "lora rc=$rc"
[ $rc -eq 0 ] || { echo "=== $(date -Is) download FAILED (lora)"; exit 1; }
hf download unsloth/Qwen3.8-27B-GGUF Qwen3.8-27B-UD-Q6_K.gguf --local-dir "$B"; rc=$?; echo "base rc=$rc"
[ $rc -eq 0 ] || { echo "=== $(date -Is) download FAILED (base)"; exit 1; }
ls -l "$B" "$L"
echo "=== $(date -Is) download done"
