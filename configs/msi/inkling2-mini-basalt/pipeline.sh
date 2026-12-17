#!/bin/bash
# Inkling 2 Mini on Basalt (jesdga95/basalt main, pack NVFP4-DQ8) pilot on the RTX 5090.
#   stop prod -> serve on 8103 at reasoning effort high -> smoke, probe, tool call, vision, coding prompts
#   -> teb full + hm3 -> VulcanBench v1 through pi -> restart at effort none -> probe, teb full + hm3 (if time is left)
#   -> restore prod (ALWAYS, via trap)
# Required: BRIDGE (the lib-prod restore call needs it before anything is stopped)
#   systemd-run --user --unit basalt-pilot --collect bash "$PWD/configs/msi/inkling2-mini-basalt/pipeline.sh"
# Env: SKIP="" (space list: vision coding teb v1 none)   SUITE=v1 (VulcanBench suite)   HARD_END_MIN=135 (the suite is
#      stopped this many minutes after prod stopped)   SCEN="TC-58" SEEDS="42 43 44" (only these teb scenarios, then restore)
set -uo pipefail
SKIP=" ${SKIP:-} "
R="$HOME/runs"; B=${BASALT_HOME:-$HOME/basalt}; S=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); T=$S/../pi-adapted-exl3
ROOT="$(cd "$S/../../.." && pwd)"
TEB=${TC_TEB:-$HOME/teb-venv/bin/tool-eval-bench}; SMI=/usr/lib/wsl/lib/nvidia-smi; VB=${VB:-$HOME/VulcanBench-main}
PACK=$B/models/Inkling-2-Mini-NVFP4-DQ8.basalt
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
BASE=http://$LANIP:8103; URL=$BASE/v1; P=$R/basalt
LOG=$P-pipeline.log; exec >>"$LOG" 2>&1
echo "=== $(date -Is) pipeline start SKIP=$SKIP base=$BASE commit=$(git -C $B rev-parse --short HEAD)"
skip() { case "$SKIP" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
gpu() { $SMI --query-gpu=memory.used --format=csv,noheader; }
FAILED=
bad() { FAILED="$FAILED $1"; echo "=== $(date -Is) CHECK FAILED: $1"; }
[ -n "$LANIP" ] || { echo "no 192.168.x LAN IP"; exit 1; }
for f in $S/pipeline.sh $S/../inkling2-mini-strata/vision.py $T/lib-prod.sh $T/ab-pi.py; do grep -q $'\r' "$f" && { echo "CRLF in $f"; exit 1; }; done
[ -f $PACK ] || { echo "no model"; exit 1; }
[ -x $B/bin/basalt ] || { echo "no engine"; exit 1; }
source $T/lib-prod.sh || exit 1
export PATH=$B/.venv/bin:/usr/local/cuda-13/bin:$PATH LD_LIBRARY_PATH=/usr/local/cuda-13/lib64:${LD_LIBRARY_PATH:-}

port_in_use $BASE && { echo "REFUSING: a server already answers on $BASE"; exit 1; }
SERVER_PID=
stop_server() { [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null; sleep 5; pkill -f "$B/bin/basalt" || true; sleep 8; SERVER_PID=; }
kill_containers() {  # only the vb-pi- containers that started after this run's VulcanBench setup
  local id; [ -f $P-containers.before ] || return 0
  for id in $(docker ps -q --filter name=vb-pi-); do grep -qx "$id" $P-containers.before || docker kill "$id" >/dev/null 2>&1; done
}
restore() {
  echo "=== $(date -Is) restoring prod"
  stop_server
  kill_containers
  prod_restore; local rc=$?
  echo "=== $(date -Is) restore rc=$rc gpu=$(gpu)"
  return $rc
}
finish() {
  local rc=$?
  restore || FAILED="$FAILED restore-production"
  if [ -n "$FAILED" ]; then echo "=== $(date -Is) FAILED:$FAILED"; [ $rc -ne 0 ] || rc=1; fi
  echo "=== $(date -Is) pipeline exit rc=$rc"
  exit $rc
}
trap finish EXIT
prod_stop
T0=$(date +%s)
mins() { echo $(( ($(date +%s) - T0) / 60 )); }
left() { echo $(( ${HARD_END_MIN:-135} - $(mins) )); }
echo "=== $(date -Is) prod stopped gpu=$(gpu)"

M=
( umask 077; openssl rand -hex 16 > $P-api-key ) || exit 1
export API_KEY=$(cat $P-api-key)
ask() { curl -sS -m ${2:-600} $URL/chat/completions -H 'content-type: application/json' -H "authorization: Bearer $API_KEY" -d "$1"; }
start_server() {  # start_server CTX EFFORT LOGFILE: status 0 when the model answers a smoke request
  cd $B || return 1
  bin/basalt serve $PACK --max-context $1 --kv fp8 --vision dynamic --reasoning-effort $2 --alias inkling-2-mini-basalt --fit-max-tokens --host 0.0.0.0 --port 8103 --api-key-file $P-api-key > $3 2>&1 &
  SERVER_PID=$!
  wait_ready $SERVER_PID $BASE || { echo "server not ready"; tail -30 $3 | cut -c1-300; return 1; }
  M=$(curl -fsS -m 10 -H "authorization: Bearer $API_KEY" $URL/models | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"][0]["id"])') || return 1
  local smoke
  smoke=$(ask "{\"model\":\"$M\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with the single word OK.\"}],\"max_tokens\":2000}" 900) || { echo "smoke request failed"; tail -30 $3 | cut -c1-300; return 1; }
  echo "$smoke" | head -c 900; echo
  echo "$smoke" | python3 -c 'import json,sys; c=json.load(sys.stdin)["choices"][0]; sys.exit(0 if "OK" in (c["message"].get("content") or "") else 1)' || { echo "smoke answer has no OK"; return 1; }
  echo "=== $(date -Is) server up ctx=$1 effort=$2 model=$M gpu=$(gpu)"
}
speed() {  # prints the decode speed (tok/s, whole request) of one long answer
  local t0 t1 n
  t0=$(date +%s.%N)
  n=$(ask "{\"model\":\"$M\",\"max_tokens\":1500,\"temperature\":1.0,\"seed\":42,\"messages\":[{\"role\":\"user\",\"content\":\"Write a Python module with an LRU cache class, a TTL cache class and unit tests for both. Code only.\"}]}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["usage"]["completion_tokens"])') || { echo 0; return; }
  t1=$(date +%s.%N)
  python3 -c "print(int($n / ($t1 - $t0)))"
}
probe() {  # one fixed reasoning question: completion_tokens against the visible answer shows the thinking
  ask "{\"model\":\"$M\",\"max_tokens\":8000,\"temperature\":1.0,\"seed\":42,\"messages\":[{\"role\":\"user\",\"content\":\"A farmer has 17 sheep, sells 5, buys twice as many as he has left, then loses a third of the flock. How many sheep remain? Give the number and one line of working.\"}]}" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin); m=r["choices"][0]["message"]; print("usage", r.get("usage"), "answer_chars", len(m.get("content") or ""), "reasoning_chars", len(m.get("reasoning_content") or ""), "|", (m.get("content") or "")[:300].replace("\n"," "))'
}
teb() {  # teb TAG: full run and Hard Mode x3
  local common=(--model $M --backend vllm --base-url $URL --api-key $API_KEY --temperature 1.0 --seed 42 --parallel 1 --no-live --timeout 300) k rc
  echo "=== $(date -Is) teb full ($1)"
  timeout $(( $(left) * 60 )) $TEB run "${common[@]}" --label basalt-inkling-$1-full --json-file $P-teb-$1-full.json > $P-teb-$1-full.log 2>&1; rc=$?; echo "rc=$rc"; [ $rc -eq 0 ] || bad teb-$1-full
  echo "=== $(date -Is) teb hm3 ($1)"
  timeout $(( $(left) * 60 )) $TEB run "${common[@]}" --hardmode-only --trials 3 --label basalt-inkling-$1-hm3 --json-file $P-teb-$1-hm3.json > $P-teb-$1-hm3.log 2>&1; rc=$?; echo "rc=$rc"; [ $rc -eq 0 ] || bad teb-$1-hm3
  for k in full hm3; do
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("teb", sys.argv[2], "final", d.get("final_score"), "deploy", d.get("deployability"), "resp", d.get("responsiveness"), "safety", d.get("safety_warnings"))' $P-teb-$1-$k.json "$1-$k" || echo "teb $1-$k ERR"
  done
}

# ---- serve at effort high: the largest context that keeps the speed ----
CTX=
for c in 262144 131072; do
  start_server $c high $P-server-high.log || { stop_server; continue; }
  sp=$(speed); echo "=== $(date -Is) ctx=$c decode=$sp tok/s gpu=$(gpu)"
  if [ "${sp:-0}" -ge 60 ]; then CTX=$c; break; fi
  stop_server
done
[ -n "$CTX" ] || { echo "no context gave 60 tok/s"; exit 1; }
grep -i -E "experts|slots|context|kv" $P-server-high.log | head -12 | cut -c1-240
echo "--- probe (effort high)"; probe
echo "--- probe (request sets reasoning_effort none)"
ask "{\"model\":\"$M\",\"max_tokens\":8000,\"temperature\":1.0,\"seed\":42,\"reasoning_effort\":\"none\",\"messages\":[{\"role\":\"user\",\"content\":\"A farmer has 17 sheep, sells 5, buys twice as many as he has left, then loses a third of the flock. How many sheep remain? Give the number and one line of working.\"}]}" | python3 -c 'import json,sys; r=json.load(sys.stdin); m=r["choices"][0]["message"]; print("usage", r.get("usage"), "reasoning_chars", len(m.get("reasoning_content") or ""))'
echo "--- tool-call smoke"
ask "{\"model\":\"$M\",\"max_tokens\":4000,\"messages\":[{\"role\":\"user\",\"content\":\"What is the weather in Madrid right now?\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"get_weather\",\"description\":\"Current weather for a city\",\"parameters\":{\"type\":\"object\",\"properties\":{\"city\":{\"type\":\"string\"}},\"required\":[\"city\"]}}}]}" 300 \
  | python3 -c 'import json,sys; r=json.load(sys.stdin); m=r["choices"][0]["message"]; print("tool_calls", json.dumps(m.get("tool_calls"))[:400], "| content", (m.get("content") or "")[:200], "| usage", r.get("usage"))'

if [ -n "${SCEN:-}" ]; then  # SCEN="TC-58" SEEDS="42 43": only these teb scenarios, one run per seed, then restore
  for s in ${SEEDS:-42}; do
    echo "=== $(date -Is) teb $SCEN seed=$s"
    $TEB run --model $M --backend vllm --base-url $URL --api-key $API_KEY --temperature 1.0 --seed $s --parallel 1 --no-live --timeout 300 \
      --scenarios $SCEN --label basalt-inkling-scen-s$s --json-file $P-teb-scen-s$s.json > $P-teb-scen-s$s.log 2>&1; echo "rc=$?"
    grep '"scenario_result"' $P-teb-scen-s$s.log | cut -c1-300
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("safety", d.get("safety_warnings"))' $P-teb-scen-s$s.json
  done
  exit 0
fi
if ! skip vision; then
  echo "=== $(date -Is) vision check"
  t0=$(date +%s); MAX_TOKENS=6000 python3 $S/../inkling2-mini-strata/vision.py $URL $M > $P-vision.log 2>&1; rc=$?; echo "vision rc=$rc seconds=$(( $(date +%s) - t0 ))"; [ $rc -eq 0 ] || bad vision; tail -8 $P-vision.log | cut -c1-400
fi
if ! skip coding; then
  echo "=== $(date -Is) realistic coding prompts (temperature 1.0 = model card)"
  rm -f $P-ab.json.samples.jsonl
  python3 $T/ab-pi.py $URL $M basalt-inkling-high $P-ab.json '{"temperature":1.0,"top_p":1.0,"top_k":0}' || bad coding-prompts
fi
skip teb || teb high
curl -fsS -m 5 $BASE/health >/dev/null || { echo "server died during gates"; tail -20 $P-server-high.log | cut -c1-300; exit 1; }

# ---- VulcanBench v1 through pi (pi sends no effort: the server default, high, applies) ----
SUITE=${SUITE:-v1}
if ! skip v1; then
  CFG="$HOME/opt/pi-config-basalt"; mkdir -p "$CFG"
  cat > $CFG/models.json <<EOF
{
  "providers": {
    "local": {
      "baseUrl": "$URL",
      "api": "openai-completions",
      "apiKey": "$API_KEY",
      "compat": {
        "supportsDeveloperRole": false,
        "supportsUsageInStreaming": true,
        "maxTokensField": "max_tokens"
      },
      "models": [
        { "id": "$M", "reasoning": false, "input": ["text"], "contextWindow": $CTX, "maxTokens": 32768,
          "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 } }
      ]
    }
  }
}
EOF
  export VULCANBENCH_PI_NODE="$HOME/opt/node/bin/node"
  export VULCANBENCH_PI_CLI="$HOME/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js"
  export VULCANBENCH_PI_SHA256=$(sha256sum "$VULCANBENCH_PI_CLI" | cut -d' ' -f1)
  export VULCANBENCH_PI_CONFIG=$CFG PI_LOCAL_API_KEY=$API_KEY VULCANBENCH_PI_THINKING=off
  cd $VB || exit 1
  echo "{\"pi:local/$M\": {\"input\": 0, \"output\": 0}}" > $P-pricing.json; export VULCANBENCH_PRICING=$P-pricing.json
  docker ps -q > $P-containers.before
  LIMIT=$(( $(left) * 60 ))
  if [ $LIMIT -gt 1200 ]; then
    echo "=== $(date -Is) vulcanbench $SUITE through pi model=pi:local/$M server effort=high limit=${LIMIT}s"
    timeout $LIMIT .venv/bin/vulcanbench run --suite $SUITE --max-concurrency 1 --model "pi:local/$M" --agent-container --sandbox docker \
      --effort low --no-judges --allow-dirty --fail-under 0 > "$P-vulcan-$SUITE.log" 2>&1
    rc=$?; echo "=== $(date -Is) done $SUITE rc=$rc (124 = stopped by the time limit)"; [ $rc -eq 0 ] || bad vulcanbench-$SUITE; grep -i "retried\|errored\|pass@1" "$P-vulcan-$SUITE.log" | cut -c1-220
    kill_containers
  else
    echo "=== $(date -Is) $SUITE NOT started: $(mins) min used"
  fi
  echo "gpu after v1: $(gpu)"
fi

# ---- effort none: the level Strata forced (teb only) ----
if ! skip none; then
  if [ "$(left)" -ge 20 ] || [ -n "${NONE_ALWAYS:-}" ]; then
    echo "=== $(date -Is) effort none arm"
    stop_server
    if start_server $CTX none $P-server-none.log; then echo "--- probe (effort none)"; probe; teb none; else bad none-server; fi
  else
    echo "=== $(date -Is) effort none arm NOT started: $(mins) min used"
  fi
fi
echo "=== $(date -Is) pipeline finished gpu=$(gpu) minutes=$(mins)"
