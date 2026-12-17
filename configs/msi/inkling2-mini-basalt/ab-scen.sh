#!/bin/bash
# A/B helper: selected scenarios at seeds 1-10 on whatever serves port 8101. usage: ab-scen.sh TAG "TC-42 TC-12"
# --hardmode puts the Hard Mode scenarios in the pool, so a Hard Mode ID in the list is run. Each invocation writes to
# a new directory, $R/ab-TAG-scen-<IDs>-<time>-XXXX. Exit status 1 if a run failed or a requested scenario has no grade.
# The runs of 2026-11-27 wrote to $R/ab-TAG-scen-s*.{json,log} (an earlier version of this script).
# Tests: bash test-helpers.sh (stubs).
set -uo pipefail
T=${1:?tag}; S=${2:-TC-42}; R=${R:-$HOME/runs}; TEB=${TEB:-$HOME/teb-venv/bin/tool-eval-bench}
D=$(mktemp -d "$R/ab-$T-scen-$(echo $S | tr ' ' '+')-$(date +%Y%m%dT%H%M%S)-XXXX") || exit 1
FAILED=
echo "=== $(date -Is) $T scenarios: $S results=$D"
for s in 1 2 3 4 5 6 7 8 9 10; do
  $TEB run --model inkling-2-mini-basalt --backend vllm --base-url http://127.0.0.1:8101/v1 --temperature 1.0 --parallel 1 --no-live --timeout 300 \
    --seed $s --hardmode --scenarios $S --label ab-$T-scen-s$s --json-file $D/s$s.json > $D/s$s.log 2>&1; rc=$?
  grep -h scenario_result $D/s$s.log | WANT="$S" RC=$rc python3 -c '
import json, os, sys
got = {r["scenario_id"]: r["points"] for r in map(json.loads, sys.stdin)}
missing = [i for i in os.environ["WANT"].split() if i not in got]
print(sys.argv[1], " ".join("%s:%s" % kv for kv in got.items()) or "no grades",
      ("| NOT GRADED: " + " ".join(missing)) if missing else "", ("| benchmark status " + os.environ["RC"]) if os.environ["RC"] != "0" else "")
sys.exit(1 if missing or os.environ["RC"] != "0" else 0)' "$T seed $s" || FAILED="$FAILED s$s"
done
echo "=== $(date -Is) done${FAILED:+ FAILED:$FAILED}"
[ -z "$FAILED" ]
