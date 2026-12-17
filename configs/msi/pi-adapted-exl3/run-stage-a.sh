#!/bin/bash
# Stage A for harness-hub/Qwen3.8-27B-pi-adapted: stop prod -> serve base UD-Q6_K + LoRA on 8102 -> battery -> restore prod.
# TAKES PRODUCTION DOWN for the duration (~1.5 h). Run detached:
#   systemd-run --user --unit piadapt-stage-a --collect bash <checkout>/configs/msi/pi-adapted-exl3/run-stage-a.sh
# One server load; the LoRA is toggled per arm through POST /lora-adapters.
# teb arms (full + hard-mode x3 each, seed 42):
#   lora-nothink  adapter, thinking off, our sampler (0.6/0.95/20)      <- the config the card recommends
#   lora-card     adapter, thinking off, card sampler (0.8/1.0/top-k off)
#   base-xhigh    plain base, thinking xhigh                            <- same-lane control
#   base-nothink  plain base, thinking off                              <- the card's own baseline
# Env: ARMS="..." (subset)   SKIP="" (space list of: teb ab)   XHIGH_KW (request JSON that turns xhigh thinking on)
set -uo pipefail
ARMS=${ARMS:-"lora-nothink base-xhigh lora-card base-nothink"}; SKIP=" ${SKIP:-} "
XHIGH_KW=${XHIGH_KW:-'{"reasoning_effort":"xhigh"}'}
NOTHINK_KW='{"chat_template_kwargs":{"enable_thinking":false}}'
R="$HOME/runs"; T="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEB=${TC_TEB:-$HOME/teb-venv/bin/tool-eval-bench}; SMI=/usr/lib/wsl/lib/nvidia-smi
SRV="llama.cpp-qwen38/build/bin/llama-ser[v]er"
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
BASE=http://$LANIP:8102; URL=$BASE/v1; M=qwen3.8-27b-piadapt; P=$R/piadapt
LOG=$P-stage-a.log; exec >>"$LOG" 2>&1
echo "=== $(date -Is) stage A start url=$URL arms=$ARMS skip=$SKIP xhigh=$XHIGH_KW"
skip() { case "$SKIP" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
gpu() { $SMI --query-gpu=memory.used --format=csv,noheader; }
FAILED=
bad() { FAILED="$FAILED $1"; echo "=== $(date -Is) CHECK FAILED: $1"; }

# Preflight BEFORE touching prod.
[ -n "$LANIP" ] || { echo "no 192.168.x LAN IP"; exit 1; }
for f in $T/serve-piadapt-test.sh $T/ab-pi.py $T/lib-prod.sh; do grep -q $'\r' "$f" && { echo "CRLF in $f"; exit 1; }; done
bash -n $T/serve-piadapt-test.sh || exit 1
source $T/lib-prod.sh || exit 1
for f in "$TEB" "$HOME/models/unsloth/Qwen3.8-27B-GGUF/Qwen3.8-27B-UD-Q6_K.gguf" \
         "$HOME/models/harness-hub/Qwen3.8-27B-pi-adapted-GGUF/Qwen3.8-27B-pi-lora-F16.gguf"; do
  [ -e "$f" ] || { echo "missing $f"; exit 1; }
done

port_in_use $BASE && { echo "REFUSING: a server already answers on $BASE"; exit 1; }
SERVER_PID=
restore() {
  echo "=== $(date -Is) restoring prod"
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  pkill -f "$SRV" || true
  for i in $(seq 1 30); do pgrep -f "$SRV" >/dev/null || break; sleep 1; done; sleep 4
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

bash $T/serve-piadapt-test.sh > $P-server.log 2>&1 &
SERVER_PID=$!
wait_ready $SERVER_PID $BASE || { echo "server failed to come up"; tail -40 $P-server.log | cut -c1-300; exit 1; }
echo "=== $(date -Is) server up gpu=$(gpu)"

setlora() {  # $1 = scale
  curl -fsS -m 30 -X POST $BASE/lora-adapters -H 'content-type: application/json' -d "[{\"id\":0,\"scale\":$1}]" >/dev/null || { echo "lora toggle failed"; return 1; }
  echo "lora now: $(curl -s -m 10 $BASE/lora-adapters | cut -c1-200)"
}

for A in $ARMS; do
  TEMP=0.6; TOPP=0.95; TOPK=20
  case "$A" in
    lora-nothink) S=1.0; KW=$NOTHINK_KW ;;
    lora-card)    S=1.0; KW=$NOTHINK_KW; TEMP=0.8; TOPP=1.0; TOPK=0 ;;
    base-xhigh)   S=0.0; KW=$XHIGH_KW ;;
    base-nothink) S=0.0; KW=$NOTHINK_KW ;;
    *) echo "unknown arm $A"; continue ;;
  esac
  echo "=== $(date -Is) arm $A scale=$S kw=$KW temp=$TEMP"
  setlora $S || { bad lora-toggle-$A; break; }
  if ! skip teb; then
    COMMON=(--model $M --backend llamacpp --base-url $URL --temperature $TEMP --top-p $TOPP --top-k $TOPK --min-p 0.0 --seed 42 --backend-kwargs "$KW" --parallel 1 --no-live --timeout 300)
    echo "=== $(date -Is) teb $A full"
    $TEB run "${COMMON[@]}" --label piadapt-$A-full --json-file $P-$A-teb-full.json > $P-$A-teb-full.log 2>&1; rc=$?; echo "rc=$rc"; [ $rc -eq 0 ] || bad teb-full-$A
    echo "=== $(date -Is) teb $A hm3"
    $TEB run "${COMMON[@]}" --hardmode-only --trials 3 --label piadapt-$A-hm3 --json-file $P-$A-teb-hm3.json > $P-$A-teb-hm3.log 2>&1; rc=$?; echo "rc=$rc"; [ $rc -eq 0 ] || bad teb-hm3-$A
  fi
  if ! skip ab && [ "$A" = lora-nothink ]; then
    echo "=== $(date -Is) realistic prompts ($A)"
    rm -f $P-$A-ab.json.samples.jsonl
    python3 $T/ab-pi.py $URL $M piadapt-$A $P-$A-ab.json "$KW" || bad coding-prompts-$A
  fi
  curl -fsS -m 5 $BASE/health >/dev/null 2>&1 || { bad server-died-$A; tail -20 $P-server.log | cut -c1-300; break; }
done

echo "=== $(date -Is) battery done gpu=$(gpu)"
P=$P python3 - <<'PY'
import json, os, glob
for f in sorted(glob.glob(os.environ["P"] + "-*-teb-*.json")):
    try:
        d = json.load(open(f)); print(os.path.basename(f), "final", d.get("final_score"), "deploy", d.get("deployability"), "resp", d.get("responsiveness"), "safety", d.get("safety_warnings"))
    except Exception as e: print(f, "ERR", e)
PY
# grep -c prints 0 and returns 1 when nothing matches: that is a clean log, not a failure.
n=$(grep -ciE "error|500 " $P-server.log); rc=$?
[ $rc -le 1 ] || { echo "cannot read $P-server.log"; exit $rc; }
echo "server.log error-ish lines: $n"
