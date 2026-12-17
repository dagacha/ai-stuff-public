#!/bin/bash
# TC-58 on live production (ThinkingCap EXL3, port 8101), xhigh, seeds 42 43 44 at temperature 0.6 and 1.0. No service is stopped.
R="$HOME/runs"; TEB=${TC_TEB:-$HOME/teb-venv/bin/tool-eval-bench}
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
for t in 0.6 1.0; do for s in 42 43 44; do
  f=$R/prod-tc58-t$t-s$s
  $TEB run --model thinkingcap-qwen3.8-27b-exl3-5.5bpw --backend vllm --base-url http://$LANIP:8101/v1 --temperature $t --top-p 0.95 --top-k 20 --min-p 0.0 --seed $s \
    --backend-kwargs '{"reasoning_effort":"xhigh"}' --parallel 1 --no-live --scenarios TC-58 --label prod-tc58-t$t-s$s --json-file $f.json > $f.log 2>&1
  echo "temp=$t seed=$s rc=$? $(grep -o '"status": "[a-z]*"' $f.log | tail -1) $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("safety_warnings"))' $f.json)"
done; done
systemctl --user is-active qwen38-exl3
