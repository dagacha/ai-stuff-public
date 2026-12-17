#!/bin/bash
# pi-in-the-loop VulcanBench for harness-hub/Qwen3.8-27B-pi-adapted. For each (arm, suite): serve the arm on
# 8102 (llama.cpp, base UD-Q6_K, 131K ctx) -> vulcanbench (0.10.0 checkout ~/VulcanBench-main + local pi port,
# pi 1.5.2 inside each task's docker image) -> next. Restores prod at the end, whatever happens.
# TAKES PRODUCTION DOWN for the whole run (hours). Run detached:
#   systemd-run --user --unit piadapt-vulcan --collect bash <checkout>/configs/msi/pi-adapted-exl3/run-pi-vulcan.sh
# Arms:  lora = adapter + thinking off | base-nothink = base, thinking off | base-xhigh = base, xhigh thinking
# Env:   PLAN="arm:suite ..."  (default below)   TASK=<id> TASKS_ROOT=tasks/v1 (single-task smoke; PLAN = arms only)
#        TAG=<suffix for log names>   NO_START_AFTER=<epoch seconds> (do not start another plan item after this)
# The default PLAN is the four suite runs in the report. The reported run (TAG=vulcan2, 2026-11-18
# 22:28 GMT) had two more items in its queue and a start limit that stopped it after lora:v3:
#   PLAN="lora:v1 base-xhigh:v1 base-nothink:v1 lora:v3 base-xhigh:v3 base-nothink:v3" NO_START_AFTER=<06:30 GMT>
# The two base v3 items (46 tasks, hours of production downtime) did not run and are not in the default.
# Reruns after the npm offline fix (the report table uses them in place of the first attempts):
#   PLAN="lora:task=ts-deep-merge lora:task=ts-event-emitter"
#   PLAN="base-xhigh:task=ts-deep-merge base-xhigh:task=ts-event-emitter base-xhigh:task=ts-debounce"
#   PLAN="base-nothink:task=ts-debounce base-nothink:task=ts-schema-validate base-nothink:task=ts-retry-backoff"
# Exit status: not 0 if a server start, a suite run (also one with errored or skipped tasks), or the
# production restore fails.
set -uo pipefail
PLAN=${PLAN:-"lora:v1 base-xhigh:v1 base-nothink:v1 lora:v3"}
TASK=${TASK:-}; TASKS_ROOT=${TASKS_ROOT:-tasks/v1}; TAG=${TAG:-vulcan}
R="$HOME/runs"; T="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VB="${VB:-$HOME/VulcanBench-main}"; SMI=/usr/lib/wsl/lib/nvidia-smi
SRV="llama.cpp-qwen38/build/bin/llama-ser[v]er"
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
BASE=http://$LANIP:8102; P=$R/piadapt-$TAG
LOG=$P.log; exec >>"$LOG" 2>&1
echo "=== $(date -Is) pi vulcan start plan=$PLAN task=$TASK base=$BASE"
gpu() { $SMI --query-gpu=memory.used --format=csv,noheader; }
FAILED=
bad() { FAILED="$FAILED $1"; echo "=== $(date -Is) CHECK FAILED: $1"; }

export VULCANBENCH_PI_NODE="$HOME/opt/node/bin/node"
export VULCANBENCH_PI_CLI="$HOME/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js"
export VULCANBENCH_PI_SHA256=$(sha256sum "$VULCANBENCH_PI_CLI" | cut -d' ' -f1)
export VULCANBENCH_PI_CONFIG="$HOME/opt/pi-config" PI_LOCAL_API_KEY=${PI_LOCAL_API_KEY:-local}

# Preflight BEFORE touching prod.
[ -n "$LANIP" ] || { echo "no 192.168.x LAN IP"; exit 1; }
grep -q "$LANIP:8102" $VULCANBENCH_PI_CONFIG/models.json || { echo "models.json does not point at $LANIP:8102"; exit 1; }
for f in $T/serve-piadapt-test.sh $T/lib-prod.sh; do grep -q $'\r' "$f" && { echo "CRLF in $f"; exit 1; }; done
source $T/lib-prod.sh || exit 1
docker info >/dev/null 2>&1 || { echo "docker not available"; exit 1; }
cd $VB || exit 1
grep -q _agent_container_argv harness/agent/pi_agent.py || { echo "pi linux port not applied"; exit 1; }
DOC=$(.venv/bin/vulcanbench harness doctor 2>&1 || true)
case "$DOC" in *"Pi 1."*) ;; *) echo "pi preflight failed"; echo "$DOC" | tail -5; exit 1 ;; esac

SERVER_PID=
stop_server() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  pkill -f "$SRV" || true
  for i in $(seq 1 30); do pgrep -f "$SRV" >/dev/null || break; sleep 1; done; sleep 4
  SERVER_PID=
}
restore() {
  echo "=== $(date -Is) restoring prod"
  stop_server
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

CUR=
serve() {  # $1 = arm
  [ "$CUR" = "$1" ] && curl -fsS -m 3 $BASE/health >/dev/null 2>&1 && return 0
  stop_server
  port_in_use $BASE && { echo "a different server answers on $BASE"; return 1; }
  ARM=$1 CTX=131072 bash $T/serve-piadapt-test.sh > $P-server-$1.log 2>&1 &
  SERVER_PID=$!
  wait_ready $SERVER_PID $BASE || { echo "server failed for arm $1"; tail -30 $P-server-$1.log | cut -c1-300; return 1; }
  CUR=$1; echo "=== $(date -Is) server up arm=$1 gpu=$(gpu)"
}

for item in $PLAN; do
  A=${item%%:*}; S=${item#*:}
  # NO_START_AFTER (epoch seconds): do not begin another plan item after this time (bounds prod downtime).
  if [ -n "${NO_START_AFTER:-}" ] && [ "$(date +%s)" -gt "$NO_START_AFTER" ]; then echo "=== $(date -Is) deadline passed, skipping $item and the rest"; break; fi
  case "$A" in
    lora)         M=qwen3.8-pi-lora;         TH=off;   EFF=low ;;
    base-nothink) M=qwen3.8-pi-base-nothink; TH=off;   EFF=low ;;
    base-xhigh)   M=qwen3.8-pi-base-xhigh;   TH=xhigh; EFF=extra-high ;;
    *) echo "unknown arm $A"; continue ;;
  esac
  serve $A || { bad server-$A; break; }
  export VULCANBENCH_PI_THINKING=$TH
  # A plan item "arm:task=ID" runs one task (from TASKS_ROOT) instead of a suite.
  if [ -n "$TASK" ]; then WHAT=(--task "$TASK" --tasks-root "$TASKS_ROOT"); N=$TASK
  elif [ "${S#task=}" != "$S" ]; then N=${S#task=}; WHAT=(--task "$N" --tasks-root "$TASKS_ROOT")
  else WHAT=(--suite "$S" --max-concurrency 1 --fail-under 0); N=$S; fi   # fail on errored or skipped tasks
  echo "=== $(date -Is) run arm=$A what=$N model=pi:local/$M thinking=$TH"
  .venv/bin/vulcanbench run "${WHAT[@]}" --model "pi:local/$M" --agent-container --sandbox docker \
    --effort $EFF --no-judges --allow-dirty > "$P-$A-$N.log" 2>&1
  rc=$?; echo "=== $(date -Is) done arm=$A what=$N rc=$rc"; [ $rc -eq 0 ] || bad vulcanbench-$A-$N; tail -6 "$P-$A-$N.log" | cut -c1-220
  [ -n "$TASK" ] && [ "$S" != "$A" ] && true
done
echo "=== $(date -Is) plan finished gpu=$(gpu)"
