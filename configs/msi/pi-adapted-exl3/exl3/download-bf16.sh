#!/bin/bash
# BF16 base Qwen/Qwen3.8-27B (54 GB, 18 shards) + the PEFT adapter (safetensors) for the merge -> EXL3 path.
# Pinned revisions. Resumable: restart the unit. Does not touch prod.
#   systemd-run --user --unit piadapt-bf16-dl --collect bash <checkout>/configs/msi/pi-adapted-exl3/exl3/download-bf16.sh
# Success signal for pipeline.sh: the file $OK with the two revisions. The script removes it at the
# start and writes it only when both downloads return 0. A failed download gives exit status 1.
# Env (tests): HF_DL_LOG, HF_DL_OK, HF_DL_BASE, HF_DL_ADAPTER.
set -uo pipefail
export PATH="$HOME/.local/bin:$PATH"
ADAPTER_REV=78eacecca691deb59f703fc270120e2e5b2e0194
BASE_REV=37561816e66b5b9153b1b64c10968c18c1e6f4a0
LOG=${HF_DL_LOG:-$HOME/runs/piadapt-bf16-dl.log}
OK=${HF_DL_OK:-$HOME/runs/piadapt-bf16-dl.ok}
B=${HF_DL_BASE:-$HOME/models/Qwen/Qwen3.8-27B}; A=${HF_DL_ADAPTER:-$HOME/models/harness-hub/Qwen3.8-27B-pi-adapted}
mkdir -p "$B" "$A"; exec >>"$LOG" 2>&1
rm -f "$OK"
echo "=== $(date -Is) download start"
hf download harness-hub/Qwen3.8-27B-pi-adapted --revision $ADAPTER_REV \
  adapter_config.json adapter_model.safetensors chat_template.jinja tokenizer.json tokenizer_config.json README.md \
  --local-dir "$A"; rc=$?; echo "adapter rc=$rc"
[ $rc -eq 0 ] || { echo "=== $(date -Is) download FAILED (adapter)"; exit 1; }
hf download Qwen/Qwen3.8-27B --revision $BASE_REV --local-dir "$B"; rc=$?; echo "base rc=$rc"
[ $rc -eq 0 ] || { echo "=== $(date -Is) download FAILED (base)"; exit 1; }
du -sh "$B" "$A"; ls "$B" | wc -l
echo "$ADAPTER_REV $BASE_REV" > "$OK.tmp" && mv -f "$OK.tmp" "$OK"
echo "=== $(date -Is) download done"
