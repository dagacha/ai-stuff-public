#!/bin/bash
# tool-eval-bench on live production (ThinkingCap EXL3, port 8101). No service is stopped.
# Same arguments as the 2026-09-24 prod xhigh run (tc38-prod-teb-xhigh-*).
set -uo pipefail
R="$HOME/runs"; TEB=${TC_TEB:-$HOME/teb-venv/bin/tool-eval-bench}; D=$(date +%Y%m%d)
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
URL=http://$LANIP:8101/v1; M=thinkingcap-qwen3.8-27b-exl3-5.5bpw
exec >>$R/prod-teb-$D.log 2>&1
echo "=== $(date -Is) start url=$URL"
C=(--model $M --backend vllm --base-url $URL --temperature 0.6 --top-p 0.95 --top-k 20 --min-p 0.0 --seed 42 --backend-kwargs '{"reasoning_effort":"xhigh"}' --parallel 1 --no-live)
$TEB run "${C[@]}" --label prod-xhigh-$D-full --json-file $R/prod-teb-$D-xhigh-full.json > $R/prod-teb-$D-xhigh-full.log 2>&1; echo "full rc=$?"
echo "=== $(date -Is) hm3"
$TEB run "${C[@]}" --hardmode-only --trials 3 --label prod-xhigh-$D-hm3 --json-file $R/prod-teb-$D-xhigh-hm3.json > $R/prod-teb-$D-xhigh-hm3.log 2>&1; echo "hm3 rc=$?"
for k in full hm3; do python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("teb", sys.argv[2], "final", d.get("final_score"), "safety", d.get("safety_warnings"))' $R/prod-teb-$D-xhigh-$k.json $k; done
echo "=== $(date -Is) prod-teb exit"
