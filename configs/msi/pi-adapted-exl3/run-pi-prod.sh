#!/bin/bash
# The LIVE production model (:8101) through pi on VulcanBench. NO lane switch, prod stays up (but busy).
# Default = the pi-adapted lane, thinking off. The server answers any model id and echoes it, so the
# script stops if /v1/models does not list $M: results cannot get the name of a model that is not live.
# The reported ThinkingCap baseline (2026-11-19, ThinkingCap live) was:
#   M=thinkingcap-qwen3.8-27b-exl3-5.5bpw THINK=xhigh EFFORT=extra-high TAG=prod
# Run detached:
#   systemd-run --user --unit piadapt-prod --collect bash <checkout>/configs/msi/pi-adapted-exl3/run-pi-prod.sh
# Same harness as run-pi-vulcan.sh (VulcanBench-main + local pi port, pi 1.5.2 in each task's image);
# pi provider settings copied from the Windows pi config (msioffice provider), pointed straight at :8101
# (not the 8100 bridge, so the loop guard is out of the picture).
# Env: SUITES="v1 v3"   TASK=<id> TASKS_ROOT=tasks/v1 (single-task smoke)   M=<model id>   THINK=off
#      EFFORT=low (harness label only; THINK sets pi's --thinking)   TAG=prod
set -uo pipefail
SUITES=${SUITES:-"v1 v3"}; TASK=${TASK:-}; TASKS_ROOT=${TASKS_ROOT:-tasks/v1}; THINK=${THINK:-off}; TAG=${TAG:-prod}
EFFORT=${EFFORT:-low}
R="$HOME/runs"; VB="${VB:-$HOME/VulcanBench-main}"
M=${M:-qwen3.8-27b-pi-adapted-exl3-5.5bpw}
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
BASE=http://$LANIP:8101; P=$R/piadapt-$TAG
LOG=$P.log; exec >>"$LOG" 2>&1
echo "=== $(date -Is) pi prod run start model=$M suites=$SUITES task=$TASK thinking=$THINK base=$BASE"
CFG="$HOME/opt/pi-config-prod"; mkdir -p "$CFG"
cat > $CFG/models.json <<EOF
{
  "providers": {
    "local": {
      "baseUrl": "$BASE/v1",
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
export VULCANBENCH_PI_CONFIG=$CFG PI_LOCAL_API_KEY=${PI_LOCAL_API_KEY:-local} VULCANBENCH_PI_THINKING=$THINK
curl -fsS -m 5 $BASE/health >/dev/null || { echo "prod not healthy on $BASE"; exit 1; }
# Exact match with one of the ids in data[].id (a text search can match a different id).
curl -fsS -m 5 $BASE/v1/models | M=$M python3 -c '
import json, os, sys
ids = [m.get("id") for m in json.load(sys.stdin)["data"]]
print("served ids:", ids)
sys.exit(0 if os.environ["M"] in ids else 1)' || { echo "REFUSING: $BASE does not serve the model id $M"; exit 1; }
docker info >/dev/null 2>&1 || { echo "docker not available"; exit 1; }
cd $VB || exit 1
M=$M python3 - <<'PY'
import json, os
p = "pricing.local.json"; d = json.load(open(p))
d["pi:local/" + os.environ["M"]] = {"input": 0, "output": 0}
json.dump(d, open(p, "w"), indent=2)
PY
if [ -n "$TASK" ]; then SUITES=task; fi
FAILED=
for S in $SUITES; do
  if [ -n "$TASK" ]; then WHAT=(--task "$TASK" --tasks-root "$TASKS_ROOT"); N=$TASK; else WHAT=(--suite "$S" --max-concurrency 1 --fail-under 0); N=$S; fi
  echo "=== $(date -Is) run what=$N model=pi:local/$M thinking=$THINK"
  .venv/bin/vulcanbench run "${WHAT[@]}" --model "pi:local/$M" --agent-container --sandbox docker \
    --effort $EFFORT --no-judges --allow-dirty > "$P-$N.log" 2>&1
  rc=$?; echo "=== $(date -Is) done what=$N rc=$rc"; [ $rc -eq 0 ] || FAILED="$FAILED vulcanbench-$N"; tail -6 "$P-$N.log" | cut -c1-220
  curl -fsS -m 5 $BASE/health >/dev/null || { echo "prod unhealthy after $N — stopping"; FAILED="$FAILED prod-unhealthy-after-$N"; break; }
done
echo "=== $(date -Is) finished; prod health: $(curl -s -m 5 $BASE/health | head -c 120)"
# Exit status: not 0 if a run failed (for a suite: also errored or skipped tasks) or production is not healthy.
if [ -n "$FAILED" ]; then echo "=== $(date -Is) FAILED:$FAILED"; exit 1; fi
