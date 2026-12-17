#!/bin/bash
# pi-adapted Qwen3.8-27B -> production-engine candidate, end to end:
#   0 wait for the BF16 download   1 merge LoRA (CPU, prod up)   2 EXL3 5.5bpw conversion (prod DOWN from here)
#   3 serve candidate on 8102      4 gates: smoke, vision, benchmark_v2 --full, teb, coding prompts
#   5 VulcanBench v1 then v3 through pi (thinking off)           6 restore prod — ALWAYS, via trap
# Start exl3/download-bf16.sh first: step 0 waits for its "download done" log line and does not download.
# The conversion writes to a CANDIDATE directory ($OUT), never to the checkpoint that production serves.
# Promotion is NOT done here. After a good run: bash exl3/install-candidate.sh (it moves the candidate
# to the MODEL_DIR of the arm, runs promote.sh, and puts the old checkpoint back if that fails).
#   systemd-run --user --unit piadapt-exl3 --collect bash <checkout>/configs/msi/pi-adapted-exl3/exl3/pipeline.sh
# Env: START=merge|convert|serve (resume point, default merge)   SKIP="" (space list: gates v1 v3)
#      RESUME=1 (resume an interrupted conversion)   OUT=<candidate directory>
# Exit status: not 0 if a gate, a suite run, or the production restore fails.
set -uo pipefail
START=${START:-merge}; SKIP=" ${SKIP:-} "
R=$HOME/runs; T="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
C=$ROOT/configs/msi/qwen38-exl3-canary; V=${V:-$HOME/qwen38-exl3-venv}; PY=$V/bin/python
TEB=${TC_TEB:-$HOME/teb-venv/bin/tool-eval-bench}; SMI=/usr/lib/wsl/lib/nvidia-smi; VB=${VB:-$HOME/VulcanBench-main}
BASE_BF16=$HOME/models/Qwen/Qwen3.8-27B
ADAPTER=$HOME/models/harness-hub/Qwen3.8-27B-pi-adapted
MERGED=$HOME/models/harness-hub/Qwen3.8-27B-pi-merged
WORK=$HOME/models/harness-hub/pi-exl3-work
# Resolve OUT one time, here: the conversion step changes the directory before it writes.
OUT=$(readlink -m "${OUT:-$HOME/models/harness-hub/Qwen3.8-27B-pi-adapted-EXL3-5.5bpw-candidate}")
KIT=${QWEN38_EXL3_KIT:?set QWEN38_EXL3_KIT to the deployment-kit checkout}
# The checkpoints of the production arm and of the two rollback arms. A conversion must not write there.
DEPLOYED=$(for a in pi-55-mtp-262k-vision tc38-55-mtp-262k-vision 55-mtp-262k-vision; do
  d=$(. $C/$a.env; echo "$MODEL_DIR"); case "$d" in /*) ;; *) d=$KIT/$d ;; esac; readlink -m "$d"; done)
CONVERT=$ROOT/configs/msi/thinkingcap38-exl3/convert.py
M=qwen3.8-27b-pi-adapted-exl3-5.5bpw
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
BASE=http://$LANIP:8102; URL=$BASE/v1; P=$R/piexl3
LOG=$P-pipeline.log; exec >>"$LOG" 2>&1
echo "=== $(date -Is) pipeline start START=$START SKIP=$SKIP base=$BASE"
skip() { case "$SKIP" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
gpu() { $SMI --query-gpu=memory.used --format=csv,noheader; }
FAILED=
bad() { FAILED="$FAILED $1"; echo "=== $(date -Is) CHECK FAILED: $1"; }
[ -n "$LANIP" ] || { echo "no 192.168.x LAN IP"; exit 1; }
[ "$(echo "$DEPLOYED" | grep -c .)" = 3 ] || { echo "cannot read MODEL_DIR from the three deployed arms"; exit 1; }
if [ "$START" != serve ]; then
  for d in $DEPLOYED; do   # OUT must not be a deployed checkpoint or a directory in one
    case "$OUT/" in "$d"/*) echo "REFUSING: the conversion must not write to a deployed checkpoint ($d)"; exit 1 ;; esac
  done
fi
[ -f "$CONVERT" ] || { echo "missing $CONVERT"; exit 1; }
for f in $T/exl3/serve-pi-exl3-test.sh $T/exl3/merge.py $T/ab-pi.py $T/lib-prod.sh; do grep -q $'\r' "$f" && { echo "CRLF in $f"; exit 1; }; done
bash -n $T/exl3/serve-pi-exl3-test.sh || exit 1
source $T/lib-prod.sh || exit 1

# ---- 0/1: download + merge (prod stays up) ----
if [ "$START" = merge ]; then
  echo "=== $(date -Is) waiting for BF16 download"
  # download-bf16.sh writes the .ok file only when both downloads succeed, with the pinned revisions.
  eval "$(grep -E '^(ADAPTER_REV|BASE_REV)=' $T/exl3/download-bf16.sh)"
  until [ -f $R/piadapt-bf16-dl.ok ]; do
    systemctl --user is-active -q piadapt-bf16-dl || [ -f $R/piadapt-bf16-dl.ok ] \
      || { echo "the download unit is not running and there is no success file; see $R/piadapt-bf16-dl.log"; exit 1; }
    sleep 30
  done
  [ "$(cat $R/piadapt-bf16-dl.ok)" = "$ADAPTER_REV $BASE_REV" ] || { echo "the success file is for other revisions: $(cat $R/piadapt-bf16-dl.ok)"; exit 1; }
  n=$(ls $BASE_BF16/model-*.safetensors 2>/dev/null | wc -l); echo "base shards: $n"; [ "$n" = 18 ] || { echo "expected 18 shards"; exit 1; }
  [ -f $BASE_BF16/model.safetensors.index.json ] || { echo "no index"; exit 1; }
  echo "=== $(date -Is) merge (merged tensors kept in float32: the update is ~0.1% of the weights and after bf16 rounding the relative error of the applied update is 0.64)"
  rm -rf "$MERGED"
  $PY -u $T/exl3/merge.py $BASE_BF16 $ADAPTER $MERGED --dtype f32 || { echo "merge failed"; exit 1; }
  du -sh $MERGED; ls $MERGED | wc -l
fi
[ "$START" = serve ] || [ -f $MERGED/config.json ] || { echo "no merged checkpoint at $MERGED"; exit 1; }

port_in_use $BASE && { echo "REFUSING: a server already answers on $BASE"; exit 1; }
SERVER_PID=
restore() {
  echo "=== $(date -Is) restoring prod"
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  pkill -f "serve_openai.py --model $OUT" || true; sleep 8
  docker ps -q --filter name=vb-pi- | xargs -r docker kill >/dev/null 2>&1
  prod_restore; local rc=$?   # starts the units that were active before the run, not a fixed lane
  echo "=== $(date -Is) restore rc=$rc gpu=$(gpu)"
  return $rc
}
finish() {  # EXIT trap: restore production, then keep a failure visible in the exit status
  local rc=$?
  restore || FAILED="$FAILED restore-production"
  if [ -n "$FAILED" ]; then echo "=== $(date -Is) FAILED:$FAILED"; [ $rc -ne 0 ] || rc=1; fi
  exit $rc
}
trap finish EXIT
prod_stop

# ---- 2: conversion (recipe = prod TelperionAI / ThinkingCap: 5.5 bpw, head 6, mtp 4, vision bf16) ----
if [ "$START" = merge ] || [ "$START" = convert ]; then
  echo "=== $(date -Is) convert start (RESUME=${RESUME:-0}) out=$OUT"
  if [ "${RESUME:-0}" != 1 ] && [ -n "$(ls -A "$OUT" 2>/dev/null)" ]; then
    echo "REFUSING: $OUT is not empty; remove it, set RESUME=1, or set OUT to a new directory"; exit 1
  fi
  mkdir -p "$WORK" "$OUT"
  extra=(); [ "${RESUME:-0}" = 1 ] && extra=(-r)
  cd "$HOME"
  $PY -u "$CONVERT" -i "$MERGED" -w "$WORK" -o "$OUT" \
    -b 5.5 -hb 6 -mb 4 -vb 16 -cb mul1 --out_scales always -cr 250 -cc 2048 -ss 8192 -d 0 "${extra[@]}" > $P-convert.log 2>&1
  rc=$?; echo "=== $(date -Is) convert exit rc=$rc"; tail -3 $P-convert.log | cut -c1-200
  [ $rc -eq 0 ] || exit 1
  cp -n "$MERGED"/{chat_template.jinja,preprocessor_config.json,video_preprocessor_config.json,generation_config.json} "$OUT"/ 2>/dev/null
  du -sh "$OUT"
fi
[ -f $OUT/config.json ] || { echo "no converted checkpoint"; exit 1; }

# ---- 3: serve ----
MODEL_PATH="$OUT" bash $T/exl3/serve-pi-exl3-test.sh > $P-server.log 2>&1 &
SERVER_PID=$!
wait_ready $SERVER_PID $BASE || { echo "server failed: the candidate process is not ready on $BASE"; tail -30 $P-server.log | cut -c1-300; exit 1; }
echo "=== $(date -Is) server up gpu=$(gpu)"
smoke=$(curl -fsS -m 300 $URL/chat/completions -H 'content-type: application/json' \
  -d "{\"model\":\"$M\",\"enable_thinking\":false,\"messages\":[{\"role\":\"user\",\"content\":\"Reply with the single word OK.\"}],\"max_tokens\":100}") \
  || { echo "smoke request failed"; exit 1; }
echo "$smoke" | head -c 500; echo
echo "$smoke" | python3 -c 'import json,sys; c=json.load(sys.stdin)["choices"][0]; sys.exit(0 if c["finish_reason"]=="stop" and "OK" in (c["message"].get("content") or "") else 1)' \
  || { echo "smoke answer is not a complete OK"; exit 1; }

# ---- 4: gates ----
if ! skip gates; then
  echo "=== $(date -Is) vision check"
  $PY -u $C/vision-check.py --base_url $BASE --rounds 3 --json $P-vision-check.json > $P-vision-check.log 2>&1; rc=$?; echo "vision rc=$rc"; [ $rc -eq 0 ] || bad vision-check; tail -5 $P-vision-check.log | cut -c1-200
  echo "=== $(date -Is) realistic coding prompts (thinking off)"
  rm -f $P-ab.json.samples.jsonl
  python3 $T/ab-pi.py $URL $M piexl3-nothink $P-ab.json '{"enable_thinking":false}' || bad coding-prompts
  echo "=== $(date -Is) benchmark_v2 all --full"
  python3 $ROOT/benchmarks/throughput/benchmark_v2.py all --url "$URL/chat/completions" --model "$M" \
    --out $P-benchmark-v2.json --label pi-adapted-exl3-55-mtp-262k-vision \
    --full --warmups 2 --repetitions 5 --output-tokens 400 --concurrency 1 --server-max-num-seqs 1 --mtp on \
    --notes "RTX 5090; Qwen3.8-27B + pi-adapted LoRA merged, EXL3 5.5bpw own conversion; mtp drafter; NVFP4 KV; 262144 context; test port 8102" \
    > $P-benchmark-v2.log 2>&1; rc=$?; echo "benchmark_v2 rc=$rc"; [ $rc -eq 0 ] || bad benchmark_v2; tail -12 $P-benchmark-v2.log | cut -c1-200
  COMMON=(--model $M --backend vllm --base-url $URL --temperature 0.6 --top-p 0.95 --top-k 20 --min-p 0.0 --seed 42 --backend-kwargs '{"enable_thinking":false}' --parallel 1 --no-live)
  echo "=== $(date -Is) teb nothink full"
  $TEB run "${COMMON[@]}" --label piexl3-nothink-full --json-file $P-teb-full.json > $P-teb-full.log 2>&1; rc=$?; echo "rc=$rc"; [ $rc -eq 0 ] || bad teb-full
  echo "=== $(date -Is) teb nothink hm3"
  $TEB run "${COMMON[@]}" --hardmode-only --trials 3 --label piexl3-nothink-hm3 --json-file $P-teb-hm3.json > $P-teb-hm3.log 2>&1; rc=$?; echo "rc=$rc"; [ $rc -eq 0 ] || bad teb-hm3
  P=$P python3 - <<'PY'
import json, os
for k in ("full", "hm3"):
    try:
        d = json.load(open(os.environ["P"] + f"-teb-{k}.json")); print("teb", k, "final", d.get("final_score"), "deploy", d.get("deployability"), "resp", d.get("responsiveness"), "safety", d.get("safety_warnings"))
    except Exception as e: print("teb", k, "ERR", e)
PY
  curl -fsS -m 5 $BASE/health >/dev/null || { echo "server died during gates"; tail -20 $P-server.log | cut -c1-300; exit 1; }
fi

# ---- 5: VulcanBench through pi (thinking off), v1 then v3 ----
CFG="$HOME/opt/pi-config-cand"; mkdir -p "$CFG"
cat > $CFG/models.json <<EOF
{
  "providers": {
    "local": {
      "baseUrl": "$URL",
      "api": "openai-completions",
      "apiKey": "PI_LOCAL_API_KEY",
      "compat": {
        "supportsDeveloperRole": false,
        "supportsReasoningEffort": true,
        "thinkingFormat": "qwen",
        "supportsUsageInStreaming": true,
        "maxTokensField": "max_tokens"
      },
      "models": [
        { "id": "$M", "reasoning": true, "input": ["text"], "contextWindow": 262144, "maxTokens": 32768,
          "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 } }
      ]
    }
  }
}
EOF
export VULCANBENCH_PI_NODE="$HOME/opt/node/bin/node"
export VULCANBENCH_PI_CLI="$HOME/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js"
export VULCANBENCH_PI_SHA256=$(sha256sum "$VULCANBENCH_PI_CLI" | cut -d' ' -f1)
export VULCANBENCH_PI_CONFIG=$CFG PI_LOCAL_API_KEY=${PI_LOCAL_API_KEY:-local} VULCANBENCH_PI_THINKING=off
cd $VB || exit 1
python3 - <<PY
import json
p = "pricing.local.json"; d = json.load(open(p)); d["pi:local/$M"] = {"input": 0, "output": 0}
json.dump(d, open(p, "w"), indent=2)
PY
for S in v1 v3; do
  skip $S && continue
  echo "=== $(date -Is) vulcanbench $S through pi model=pi:local/$M thinking=off"
  .venv/bin/vulcanbench run --suite $S --max-concurrency 1 --model "pi:local/$M" --agent-container --sandbox docker \
    --effort low --no-judges --allow-dirty --fail-under 0 > "$P-vulcan-$S.log" 2>&1   # --fail-under 0: a run with errored or skipped tasks is a failure
  rc=$?; echo "=== $(date -Is) done $S rc=$rc"; [ $rc -eq 0 ] || bad vulcanbench-$S; grep -i "retried\|errored\|pass@1" "$P-vulcan-$S.log" | cut -c1-220
  curl -fsS -m 5 $BASE/health >/dev/null || { bad server-died-$S; tail -20 $P-server.log | cut -c1-300; break; }
done
echo "=== $(date -Is) pipeline finished gpu=$(gpu) candidate=$OUT"
echo "If the checks are good: bash $ROOT/configs/msi/pi-adapted-exl3/exl3/install-candidate.sh $OUT"
