#!/bin/bash
# tool-eval-bench on live production after the Basalt v0.5.7 + MX8 pack update (port 8101, no service is stopped).
# Same arguments as the 2026-11-22 pilot run at effort high (basalt-teb-high-*): temperature 1.0, seed 42.
#   systemd-run --user --unit basalt-057-teb --collect bash "$PWD/configs/msi/inkling2-mini-basalt/teb-057.sh"
# Each run writes to a new directory, so a score in the log is from this run. Exit status 1 if a run failed.
# The run of 2026-11-27 wrote to $R/basalt057-teb-high-*.{json,log} (an earlier version of this script).
# Tests: bash test-helpers.sh (stubs).
set -uo pipefail
R=${R:-$HOME/runs}; TEB=${TEB:-$HOME/teb-venv/bin/tool-eval-bench}
URL=http://127.0.0.1:8101/v1; M=inkling-2-mini-basalt
exec >>$R/basalt057-teb.log 2>&1
D=$(mktemp -d "$R/basalt057-teb-$(date +%Y%m%dT%H%M%S)-XXXX") || exit 1
P=$D/high; FAILED=
echo "=== $(date -Is) start url=$URL results=$D"
C=(--model $M --backend vllm --base-url $URL --temperature 1.0 --seed 42 --parallel 1 --no-live --timeout 300)
show() {  # show KIND: the scores of a run of this invocation that completed
  python3 -c '
import json, sys
d = json.load(open(sys.argv[1])); st = d.get("trial_statistics") or {}
score = "final %s" % d.get("final_score")
if st.get("trials"):  # the top-level fields are those of the last trial
    score = "mean %s over %s trials (last trial: final %s)" % (st.get("final_score_mean"), st["trials"], d.get("final_score"))
print("teb", sys.argv[2], score, "deploy", d.get("deployability"), "resp", d.get("responsiveness"), "safety", d.get("safety_warnings"))' $P-$1.json $1
}
$TEB run "${C[@]}" --label basalt057-inkling-high-full --json-file $P-full.json > $P-full.log 2>&1; rc=$?; echo "full rc=$rc"
{ [ $rc -eq 0 ] && show full; } || FAILED="$FAILED full"
echo "=== $(date -Is) hm3"
$TEB run "${C[@]}" --hardmode-only --trials 3 --label basalt057-inkling-high-hm3 --json-file $P-hm3.json > $P-hm3.log 2>&1; rc=$?; echo "hm3 rc=$rc"
{ [ $rc -eq 0 ] && show hm3; } || FAILED="$FAILED hm3"
echo "=== $(date -Is) teb exit${FAILED:+ FAILED:$FAILED}"
[ -z "$FAILED" ]
