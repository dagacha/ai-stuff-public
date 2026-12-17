#!/bin/bash
# Gates for the pi-adapted pack ON THE PRODUCTION LANE (inkling-basalt.service, port 8101).
#   swap the pack (BASALT_PACK in the user manager environment + restart) -> smoke, speed
#   -> tool-eval-bench full + Hard Mode x3 -> VulcanBench through pi -> restore the pack that production served
#   (via trap: BASALT_PACK=<that pack> + restart, then the variable is removed)
# If a lane switch stopped the unit during the run, the script removes its variable and does NOT restart the unit.
# The endpoint stays up, but it serves the candidate and it is busy. Each swap is a restart (about 10 s).
#   systemd-run --user --unit inkling-pi-gates --collect bash "$PWD/configs/msi/inkling2-mini-pi-adapted/gates.sh"
# Env: SUITES="v1 v3" (VulcanBench suites)   SKIP="" (space list: teb vulcan)   PACK=<candidate pack>
#      KEEP=1 (do not restore the production pack at the end)
# Tests: bash test-gates.sh (stubs).
# The arguments of the checks are those of the baselines: ../inkling2-mini-basalt/teb-057.sh (tool-eval-bench) and
# ../inkling2-mini-basalt/pipeline.sh (pi configuration and VulcanBench).
set -uo pipefail
SUITES=${SUITES-"v1 v3"}; SKIP=" ${SKIP:-} "
S=$(cd "$(dirname "$0")" && pwd)
R=${R:-$HOME/runs}; B=${BASALT_HOME:-$HOME/basalt-0.5.7}
PACK=${PACK:-$B/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt}
UNIT=inkling-basalt.service; M=inkling-2-mini-basalt
TEB=${TEB:-$HOME/teb-venv/bin/tool-eval-bench}; SMI=${SMI:-/usr/lib/wsl/lib/nvidia-smi}; VB=${VB:-$HOME/VulcanBench-main}
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
LOCAL=http://127.0.0.1:8101; P=$R/pi-adapted-basalt
mkdir -p $R; exec >>"$P-gates.log" 2>&1
echo "=== $(date -Is) gates start pack=$PACK suites=$SUITES skip=$SKIP"
skip() { case "$SKIP" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
gpu() { $SMI --query-gpu=memory.used --format=csv,noheader; }
FAILED=
bad() { FAILED="$FAILED $1"; echo "=== $(date -Is) CHECK FAILED: $1"; }
envpack() { systemctl --user show-environment | sed -n 's/^BASALT_PACK=//p'; }
serving() { tr '\0' ' ' < "/proc/$(systemctl --user show -p MainPID --value $UNIT)/cmdline" 2>/dev/null; }
ask() { curl -sS -m ${2:-600} $LOCAL/v1/chat/completions -H 'content-type: application/json' -d "$1"; }
wait_loaded() {  # wait_loaded PACK: the unit serves PACK and the model is loaded (10 minutes at most)
  local i
  for i in $(seq 1 120); do
    if serving | grep -qF -- "$1" && curl -fsS -m 3 $LOCAL/v1/models 2>/dev/null | M=$M python3 -c '
import json, os, sys
m = json.load(sys.stdin)["data"][0]
sys.exit(0 if m["id"] == os.environ["M"] and m.get("status", {}).get("value") == "loaded" else 1)' 2>/dev/null; then return 0; fi
    sleep 5
  done
  return 1
}

[ -n "$LANIP" ] || { echo "no 192.168.x LAN IP"; exit 1; }
[ -f "$PACK" ] || { echo "no pack $PACK"; exit 1; }
grep -q $'\r' "$S/gates.sh" && { echo "CRLF in gates.sh"; exit 1; }
systemctl --user is-active -q $UNIT || { echo "$UNIT is not active"; exit 1; }
systemctl --user show-environment | grep -q '^BASALT_PACK=' && { echo "REFUSING: BASALT_PACK is set already"; exit 1; }
ORIG=$(serving | tr ' ' '\n' | grep '\.basalt$' | head -1)
[ -f "$ORIG" ] || { echo "cannot find the pack that production serves"; exit 1; }
# -ef, not the paths: the packs of two engine directories can be hard links to one file.
[ ! "$ORIG" -ef "$PACK" ] || { echo "production serves $PACK already (as $ORIG)"; exit 1; }
skip vulcan || docker info >/dev/null 2>&1 || { echo "docker not available"; exit 1; }
echo "production pack: $ORIG"

RUNTMP=  # TMPDIR of this run's VulcanBench: pi_agent.py makes each session directory there and mounts it
kill_containers() {  # only the vb-pi- containers that mount a session directory of this run
  local id; [ -n "$RUNTMP" ] || return 0
  for id in $(docker ps -q --filter name=vb-pi-); do
    if docker inspect -f '{{range .Mounts}}{{println .Source}}{{end}}' "$id" 2>/dev/null | grep -q "^$RUNTMP/"; then
      docker kill "$id" >/dev/null 2>&1
    fi
  done
}
OWN=  # 1 from the moment this run puts BASALT_PACK in the manager environment
restore() {  # put back the pack that production served; each systemd step is checked
  local now state lane other=
  now=$(envpack)
  if [ "$now" != "$PACK" ]; then
    echo "BASALT_PACK is now '$now', not the value of this run: no change, no restart"; bad restore-superseded; return
  fi
  state=$(systemctl --user is-active $UNIT)
  for lane in $(systemctl --user show -p Conflicts --value $UNIT); do
    case "$lane" in *.service) ;; *) continue ;; esac
    case "$(systemctl --user is-active "$lane")" in active|activating) other="$other $lane" ;; esac
  done
  if [ "$state" = inactive ] || [ -n "$other" ]; then
    # A restart here would stop the other lane again (Conflicts=). The operator's switch wins.
    echo "a lane switch came during the run ($UNIT is $state; active:${other:- none}): BASALT_PACK is removed, no restart"
    systemctl --user unset-environment BASALT_PACK || { echo "unset-environment failed: BASALT_PACK=$PACK stays"; bad restore-environment; }
    bad superseded-by-lane-switch; return
  fi
  # The pack is named: the launcher default can be a different pack (a new launcher copied in before the run).
  if ! systemctl --user set-environment BASALT_PACK="$ORIG" || [ "$(envpack)" != "$ORIG" ]; then
    echo "set-environment failed: no restart. PRODUCTION STILL SERVES THE CANDIDATE. See the manual rollback in README.md."
    bad restore-environment; return
  fi
  systemctl --user restart $UNIT || echo "restart failed (rc=$?)"
  if ! wait_loaded "$ORIG"; then
    echo "production does not serve $ORIG. BASALT_PACK=$ORIG stays, thus each restart of the unit tries that pack."
    bad restore-production; return
  fi
  echo "=== $(date -Is) production serves $ORIG gpu=$(gpu)"
  systemctl --user unset-environment BASALT_PACK || { echo "unset-environment failed: BASALT_PACK=$ORIG stays"; bad restore-environment; }
}
finish() {
  local rc=$?
  kill_containers
  if [ -z "$OWN" ]; then
    echo "=== $(date -Is) this run did not change the pack: nothing to restore"
  elif [ -n "${KEEP:-}" ]; then
    echo "=== $(date -Is) KEEP is set: the candidate stays (BASALT_PACK in the manager environment)"
  else
    echo "=== $(date -Is) restoring the production pack"
    restore
  fi
  if [ -n "$FAILED" ]; then echo "=== $(date -Is) FAILED:$FAILED"; [ $rc -ne 0 ] || rc=1; fi
  echo "=== $(date -Is) gates exit rc=$rc"
  exit $rc
}
trap finish EXIT

echo "=== $(date -Is) swap to the candidate"
systemctl --user set-environment BASALT_PACK="$PACK" || { echo "set-environment failed: nothing changed"; exit 1; }
OWN=1
[ "$(envpack)" = "$PACK" ] || { echo "the manager environment does not have BASALT_PACK=$PACK"; exit 1; }
systemctl --user restart $UNIT || { echo "restart failed"; exit 1; }
wait_loaded "$PACK" || { echo "the candidate did not load"; journalctl --user -u $UNIT -n 30 --no-pager | cut -c1-300; exit 1; }
curl -fsS -m 5 $LOCAL/v1/models | python3 -c 'import json,sys; m=json.load(sys.stdin)["data"][0]; print("model", m["id"], "n_ctx", m["meta"]["n_ctx"])'
echo "=== $(date -Is) candidate loaded gpu=$(gpu)"
ask "{\"model\":\"$M\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with the single word OK.\"}],\"max_tokens\":2000}" \
  | python3 -c 'import json,sys; c=json.load(sys.stdin)["choices"][0]["message"].get("content") or ""; print("smoke:", c[:80]); sys.exit(0 if "OK" in c else 1)' \
  || { echo "smoke answer has no OK"; exit 1; }
for i in 1 2; do
  t0=$(date +%s.%N)
  n=$(ask "{\"model\":\"$M\",\"max_tokens\":1500,\"temperature\":1.0,\"seed\":42,\"messages\":[{\"role\":\"user\",\"content\":\"Write a Python module with an LRU cache class, a TTL cache class and unit tests for both. Code only.\"}]}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["usage"]["completion_tokens"])') || n=0
  python3 -c "print('decode, whole request:', int($n / ($(date +%s.%N) - $t0)), 'tok/s')"
done

if ! skip teb; then
  C=(--model $M --backend vllm --base-url $LOCAL/v1 --temperature 1.0 --seed 42 --parallel 1 --no-live --timeout 300)
  # teb-result.py prints the scores only if no scenario is missing or excluded (a timeout or a 5xx answer
  # removes a scenario from the score, and the exit status stays 0). Hard Mode: one run for each trial,
  # because the JSON of a --trials run has the scenario results of the last trial only.
  HM="$P-teb-hm3-1.json $P-teb-hm3-2.json $P-teb-hm3-3.json"
  rm -f $P-teb-full.json $P-teb-hm3.json $HM  # a result file of an earlier invocation must not be read as the result of this one
  echo "=== $(date -Is) teb full"
  $TEB run "${C[@]}" --label inkling-pi-high-full --json-file $P-teb-full.json > $P-teb-full.log 2>&1; rc=$?; echo "rc=$rc"
  { [ $rc -eq 0 ] && python3 "$S/teb-result.py" full $P-teb-full.json; } || bad teb-full
  echo "=== $(date -Is) teb hm3"
  rc=0
  for t in 1 2 3; do
    $TEB run "${C[@]}" --hardmode-only --label inkling-pi-high-hm3-$t --json-file $P-teb-hm3-$t.json > $P-teb-hm3-$t.log 2>&1; r=$?
    echo "trial $t rc=$r"; [ $r -eq 0 ] || rc=$r
  done
  python3 "$S/teb-result.py" hm $HM || rc=1
  [ $rc -eq 0 ] || bad teb-hm3
fi

if ! skip vulcan; then
  CFG=${CFG:-$HOME/opt/pi-config-inkling-pi}; mkdir -p "$CFG"
  cat > $CFG/models.json <<EOF
{
  "providers": {
    "local": {
      "baseUrl": "http://$LANIP:8101/v1",
      "api": "openai-completions",
      "apiKey": "local",
      "compat": {
        "supportsDeveloperRole": false,
        "supportsUsageInStreaming": true,
        "maxTokensField": "max_tokens"
      },
      "models": [
        { "id": "$M", "reasoning": false, "input": ["text"], "contextWindow": 262144, "maxTokens": 32768,
          "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 } }
      ]
    }
  }
}
EOF
  export VULCANBENCH_PI_NODE="$HOME/opt/node/bin/node"
  export VULCANBENCH_PI_CLI="$HOME/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js"
  export VULCANBENCH_PI_SHA256=$(sha256sum "$VULCANBENCH_PI_CLI" | cut -d' ' -f1)
  export VULCANBENCH_PI_CONFIG=$CFG PI_LOCAL_API_KEY=local VULCANBENCH_PI_THINKING=off
  echo "{\"pi:local/$M\": {\"input\": 0, \"output\": 0}}" > $P-pricing.json; export VULCANBENCH_PRICING=$P-pricing.json
  cd $VB || exit 1
  RUNTMP=$(mktemp -d /tmp/inkling-pi-gates-XXXXXX) || exit 1; export TMPDIR=$RUNTMP
  for SUITE in $SUITES; do
    serving | grep -qF -- "$PACK" || { echo "the unit does not serve the candidate now"; bad candidate-lost; break; }
    echo "=== $(date -Is) vulcanbench $SUITE through pi model=pi:local/$M server effort=high"
    .venv/bin/vulcanbench run --suite $SUITE --max-concurrency 1 --model "pi:local/$M" --agent-container --sandbox docker \
      --effort low --no-judges --allow-dirty --fail-under 0 > "$P-vulcan-$SUITE.log" 2>&1
    rc=$?; echo "=== $(date -Is) done $SUITE rc=$rc gpu=$(gpu)"; [ $rc -eq 0 ] || bad vulcanbench-$SUITE
    grep -i "retried\|errored\|pass@1" "$P-vulcan-$SUITE.log" | cut -c1-220; tail -6 "$P-vulcan-$SUITE.log" | cut -c1-220
    kill_containers
  done
fi
echo "=== $(date -Is) gates finished gpu=$(gpu)"
