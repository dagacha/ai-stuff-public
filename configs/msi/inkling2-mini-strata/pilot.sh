#!/bin/bash
# Inkling 2 Mini (Strata 0.2.19, strata-inkling 0.1.65, SQ-20 + vision) pilot. Needs a free GPU.
# This script does not stop or start a service. On the MSI, window.sh runs it in a maintenance window.
#   pilot.sh --check     checks the inputs; changes nothing
#   pilot.sh --cleanup   stops the server and the VulcanBench containers of the run in $RUN
#   pilot.sh             size the context -> smoke, probe, tool call, vision, coding prompts
#                        -> tool-eval-bench full + Hard Mode -> VulcanBench v1 through pi -> cleanup
# Env: RUN (result directory; default a new ~/runs/inkling-<time>), DEADLINE (epoch seconds; default now + 110 min),
#      CONTEXTS="131072 65536 32768", SKIP="" (space list: vision coding teb v1), IMAGE (vision input)
# All results of one run are in $RUN. The server needs a key that is made for the run ($RUN/api-key).
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
I=${INKLING_HOME:-$HOME/inkling}
TEB=${TC_TEB:-$HOME/teb-venv/bin/tool-eval-bench}; SMI=/usr/lib/wsl/lib/nvidia-smi; VB=${VB:-$HOME/VulcanBench-main}
PI_CLI="$HOME/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js"
AB=$HERE/../pi-adapted-exl3/ab-pi.py
export IMAGE=${IMAGE:?set IMAGE (path to a test image)}
M=inkling-2-mini-sq-20; PORT=8102
MAX_VRAM_MIB=30500; MIN_TPS=60
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
BASE=http://$LANIP:$PORT; URL=$BASE/v1

check() {
  local f rc=0
  [ -n "$LANIP" ] || { echo "no 192.168.x LAN IP"; rc=1; }
  [ -f "$I/SETUP_OK" ] || { echo "no $I/SETUP_OK: run fetch.sh"; rc=1; }
  for f in "$HERE"/*.sh "$HERE"/*.py "$AB"; do grep -q $'\r' "$f" && { echo "CRLF in $f"; rc=1; }; done
  for f in "$TEB" "$VB/.venv/bin/vulcanbench" "$PI_CLI" "$AB" "$IMAGE" "$SMI"; do [ -e "$f" ] || { echo "missing $f"; rc=1; }; done
  curl -sS -m 2 -o /dev/null "$BASE/health" 2>/dev/null && { echo "a server already answers on $BASE"; rc=1; }
  return $rc
}

cleanup() {  # only the server process group and the containers that this run started
  local pg id
  if [ -s "$RUN/server.pgid" ]; then
    pg=$(cat "$RUN/server.pgid")
    kill -TERM -- "-$pg" 2>/dev/null && { for _ in $(seq 1 15); do kill -0 -- "-$pg" 2>/dev/null || break; sleep 1; done; kill -KILL -- "-$pg" 2>/dev/null; }
    rm -f "$RUN/server.pgid"
  fi
  if [ -f "$RUN/containers.before" ]; then
    for id in $(docker ps -q --filter name=vb-pi-); do grep -qx "$id" "$RUN/containers.before" || docker kill "$id" >/dev/null 2>&1; done
    rm -f "$RUN/containers.before"
  fi
  return 0
}

case "${1:-}" in
  --check) check; exit $? ;;
  --cleanup) [ -n "${RUN:-}" ] || { echo "RUN is not set"; exit 1; }; cleanup; exit 0 ;;
esac

RUN=${RUN:-$HOME/runs/inkling-$(date +%Y%m%d-%H%M%S)}
mkdir -p "$RUN" || exit 1
exec >>"$RUN/pilot.log" 2>&1
DEADLINE=${DEADLINE:-$(( $(date +%s) + 6600 ))}
SKIP=" ${SKIP:-} "
skip() { case "$SKIP" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
left() { echo $(( DEADLINE - $(date +%s) )); }
gpu() { $SMI --query-gpu=memory.used --format=csv,noheader,nounits; }
FAILED=
bad() { FAILED="$FAILED $1"; echo "=== $(date -Is) CHECK FAILED: $1"; }
STEP_PID=
step() {  # [OUT=file] step NAME MIN_SECONDS COMMAND...: runs the command to the deadline; not started with less than MIN_SECONDS left
  local name=$1 min=$2 rc; shift 2
  if [ "$(left)" -lt "$min" ]; then echo "=== $(date -Is) $name NOT started: $(left)s left"; bad "$name-no-time"; return 1; fi
  echo "=== $(date -Is) $name ($(left)s left)"
  if [ -n "${OUT:-}" ]; then timeout "$(left)" "$@" > "$OUT" 2>&1 & else timeout "$(left)" "$@" & fi   # background: a TERM reaches the trap at once
  STEP_PID=$!; wait $STEP_PID; rc=$?; STEP_PID=
  echo "=== $(date -Is) $name rc=$rc (124 = stopped at the deadline)"
  [ $rc -eq 0 ] || bad "$name"
  return $rc
}
echo "=== $(date -Is) pilot start run=$RUN base=$BASE skip=$SKIP deadline in $(left)s"
check || exit 1
[ "$(gpu)" -lt 2000 ] || { echo "REFUSING: the GPU is in use ($(gpu) MiB)"; exit 1; }
finish() {
  local rc=$?
  trap '' TERM INT
  [ -n "$STEP_PID" ] && kill "$STEP_PID" 2>/dev/null && wait "$STEP_PID" 2>/dev/null
  cleanup
  if [ -n "$FAILED" ]; then echo "=== $(date -Is) FAILED:$FAILED"; [ $rc -ne 0 ] || rc=1; fi
  echo "=== $(date -Is) pilot exit rc=$rc gpu=$(gpu) MiB"
  exit $rc
}
trap finish EXIT
trap 'exit 143' TERM INT

( umask 077; openssl rand -hex 16 > "$RUN/api-key" ) || exit 1
export API_KEY=$(cat "$RUN/api-key")
ask() { curl -fsS -m "${2:-300}" "$URL/chat/completions" -H 'content-type: application/json' -H "authorization: Bearer $API_KEY" -d "$1"; }

start_server() {  # start_server CTX: in its own process group; status 0 when /health answers
  local pid
  cat > "$RUN/strata-inkling.json" <<JSON
{
  "exe": "$I/engine/strata-inkling",
  "args": ["--native", "$I/model/Inkling-2-Mini-SQ-20.strata", "--max-context", "$1", "--vision", "$I/model/Inkling-2-Mini-Vision.strata"],
  "cwd": "$I/control",
  "tokenizer": "$I/tokenizer",
  "model_name": "$M",
  "arch": "inkling2_loop",
  "log": "$RUN/engine-$1.log",
  "lib_dirs": ["$I/engine"],
  "drafting": "dspark",
  "parallel": 1,
  "open_browser": false
}
JSON
  # All interfaces, because the VulcanBench containers reach the server on the LAN address. /v1/* needs the key.
  STRATA_API_KEY=$API_KEY setsid "$I/control/bin/strata" serve --profile "$RUN/strata-inkling.json" --host 0.0.0.0 --port $PORT --offline > "$RUN/server-$1.log" 2>&1 &
  pid=$!
  ps -o pgid= -p $pid | tr -d ' ' > "$RUN/server.pgid"
  for _ in $(seq 1 120); do
    kill -0 $pid 2>/dev/null || return 1
    curl -fsS -m 2 "$BASE/health" >/dev/null 2>&1 && return 0
    sleep 5
  done
  return 1
}

# ---- size: the largest context with VRAM under the limit and two decode samples at the minimum speed or more ----
CTX=
for c in ${CONTEXTS:-131072 65536 32768}; do
  [ "$(left)" -gt 900 ] || break
  if start_server "$c"; then
    mem=$(gpu); ok=1
    for k in 1 2; do
      tps=$(ask '{"model":"'$M'","max_tokens":500,"temperature":1.0,"messages":[{"role":"user","content":"Write a Python function that merges overlapping intervals, with a docstring and three tests."}]}' \
        | python3 -c 'import json,sys; print(int(json.load(sys.stdin)["timings"]["predicted_per_second"]))') || tps=
      echo "$(date -Is) ctx=$c vram=${mem} MiB sample $k: ${tps:-failed} tok/s"
      case "$tps" in ''|*[!0-9]*) ok=0 ;; *) [ "$tps" -ge $MIN_TPS ] || ok=0 ;; esac
    done
    if [ $ok -eq 1 ] && [ "$mem" -lt $MAX_VRAM_MIB ]; then CTX=$c; break; fi
  else
    echo "$(date -Is) ctx=$c: the server did not start"; tail -20 "$RUN/server-$c.log" | cut -c1-300
  fi
  cleanup
done
[ -n "$CTX" ] || { echo "no context passed the size rule (VRAM < $MAX_VRAM_MIB MiB, 2 samples >= $MIN_TPS tok/s)"; exit 1; }
echo "=== $(date -Is) context $CTX; the server stays up"
TAG=inkling-sq20-ctx$CTX

# ---- smoke ----
ask '{"model":"'$M'","messages":[{"role":"user","content":"Reply with the single word OK."}],"max_tokens":200}' \
  | python3 -c 'import json,sys; c=json.load(sys.stdin)["choices"][0]["message"].get("content") or ""; print("smoke:", c[:80]); sys.exit(0 if "OK" in c else 1)' \
  || { echo "smoke failed"; exit 1; }
[ "$(curl -s -m 10 -o /dev/null -w '%{http_code}' "$URL/models")" = 401 ] || { echo "the server answers /v1 without the key"; exit 1; }
echo "--- probe: completion_tokens against the visible answer shows hidden thinking (Strata renders effort none)"
ask '{"model":"'$M'","max_tokens":8000,"temperature":1.0,"seed":42,"messages":[{"role":"user","content":"A farmer has 17 sheep, sells 5, buys twice as many as he has left, then loses a third of the flock. How many sheep remain? Give the number and one line of working."}]}' 600 \
  | python3 -c 'import json,sys; r=json.load(sys.stdin); m=r["choices"][0]["message"]; print("usage", r.get("usage"), "answer_chars", len(m.get("content") or ""), "|", (m.get("content") or "")[:300].replace("\n"," "))'
echo "--- tool-call smoke"
ask '{"model":"'$M'","max_tokens":400,"messages":[{"role":"user","content":"What is the weather in Madrid right now?"}],"tools":[{"type":"function","function":{"name":"get_weather","description":"Current weather for a city","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}}}]}' | head -c 900; echo

# ---- checks ----
skip vision || { OUT=$RUN/vision.log step vision 600 python3 "$HERE/vision.py" "$URL" $M "$IMAGE"; tail -8 "$RUN/vision.log" | cut -c1-400; }
skip coding || step coding-prompts 900 python3 "$AB" "$URL" $M $TAG "$RUN/ab.json" '{"temperature":1.0,"top_p":1.0,"top_k":0}'
if ! skip teb; then
  COMMON=(--model $M --backend vllm --base-url "$URL" --api-key "$API_KEY" --temperature 1.0 --seed 42 --parallel 1 --no-live --timeout 300)
  OUT=$RUN/teb-full.log step teb-full 600 $TEB run "${COMMON[@]}" --label $TAG-full --json-file "$RUN/teb-full.json"
  OUT=$RUN/teb-hm3.log step teb-hm3 600 $TEB run "${COMMON[@]}" --hardmode-only --trials 3 --label $TAG-hm3 --json-file "$RUN/teb-hm3.json"
  for k in full hm3; do
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("teb", sys.argv[2], "final", d.get("final_score"), "deploy", d.get("deployability"), "resp", d.get("responsiveness"), "safety", d.get("safety_warnings"))' "$RUN/teb-$k.json" $k || echo "teb $k: no result"
  done
fi

# ---- VulcanBench v1 through pi. pi sends no effort setting; Strata renders effort none. ----
vulcan_setup() {
  mkdir -p "$RUN/pi-config" || return 1
  cat > "$RUN/pi-config/models.json" <<EOF || return 1
{
  "providers": {
    "local": {
      "baseUrl": "$URL",
      "api": "openai-completions",
      "apiKey": "$API_KEY",
      "compat": { "supportsDeveloperRole": false, "supportsUsageInStreaming": true, "maxTokensField": "max_tokens" },
      "models": [
        { "id": "$M", "reasoning": false, "input": ["text"], "contextWindow": $CTX, "maxTokens": 32768,
          "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 } }
      ]
    }
  }
}
EOF
  echo "{\"pi:local/$M\": {\"input\": 0, \"output\": 0}}" > "$RUN/pricing.json" || return 1   # run-local; the checkout's pricing file is not changed
  export VULCANBENCH_PRICING=$RUN/pricing.json
  export VULCANBENCH_PI_NODE="$HOME/opt/node/bin/node" VULCANBENCH_PI_CLI=$PI_CLI
  VULCANBENCH_PI_SHA256=$(sha256sum "$PI_CLI" | cut -d' ' -f1) || return 1
  export VULCANBENCH_PI_SHA256 VULCANBENCH_PI_CONFIG=$RUN/pi-config PI_LOCAL_API_KEY=$API_KEY VULCANBENCH_PI_THINKING=off
  docker ps -q > "$RUN/containers.before" || return 1
  cd $VB
}
if ! skip v1; then
  if vulcan_setup; then
    OUT=$RUN/vulcan-v1.log step vulcanbench-v1 1200 .venv/bin/vulcanbench run --suite v1 --max-concurrency 1 --model "pi:local/$M" --agent-container --sandbox docker \
      --effort low --no-judges --allow-dirty --fail-under 0
    grep -i "retried\|errored\|pass@1" "$RUN/vulcan-v1.log" | cut -c1-220
  else
    bad vulcanbench-setup
  fi
fi
echo "=== $(date -Is) pilot finished ctx=$CTX gpu=$(gpu) MiB"
