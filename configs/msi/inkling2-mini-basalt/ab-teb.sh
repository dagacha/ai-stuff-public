#!/bin/bash
# A/B helper: Hard Mode single trial at seeds 1-5 and one full run at seed 1 on whatever serves port 8101.
# usage: ab-teb.sh TAG   (TAG names the build, e.g. old or new). No service is stopped.
# Each invocation runs all six benchmarks again and writes to a new directory, $R/ab-TAG-<time>-XXXX. The file
# build.txt there is the command line of the server at the start. Exit status 1 if a run failed.
# The runs of 2026-11-27 wrote to $R/ab-TAG-*.{json,log} (an earlier version of this script).
# Tests: bash test-helpers.sh (stubs).
set -uo pipefail
T=${1:?tag}; R=${R:-$HOME/runs}; TEB=${TEB:-$HOME/teb-venv/bin/tool-eval-bench}
C=(--model inkling-2-mini-basalt --backend vllm --base-url http://127.0.0.1:8101/v1 --temperature 1.0 --parallel 1 --no-live --timeout 300)
D=$(mktemp -d "$R/ab-$T-$(date +%Y%m%dT%H%M%S)-XXXX") || exit 1
FAILED=
sc() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sys.argv[2], "final", d.get("final_score"), "safety", [w.split(" ")[0] for w in d.get("safety_warnings") or []])' "$1" "$2" &&
       grep -h scenario_result "${1%.json}.log" | python3 -c 'import sys,json; print("   not full marks:", " ".join(r["scenario_id"][3:]+":"+str(r["points"]) for r in map(json.loads,sys.stdin) if r["points"]<2))'; }
one() {  # one NAME TITLE TEB-ARGS...: run, then print the scores only if this run completed
  local n=$1 title=$2; shift 2
  if $TEB run "${C[@]}" "$@" --label ab-$T-$n --json-file $D/$n.json > $D/$n.log 2>&1 && sc $D/$n.json "$title"; then return 0; fi
  echo "$title: FAILED (see $D/$n.log)"; FAILED="$FAILED $n"
}
{ tr '\0' ' ' < "/proc/$(systemctl --user show -p MainPID --value inkling-basalt.service)/cmdline"; } > $D/build.txt 2>/dev/null
echo "=== $(date -Is) $T results=$D server: $(cat $D/build.txt)"
for s in 1 2 3 4 5; do one hm-s$s "$T hm seed $s" --seed $s --hardmode-only; done
one full-s1 "$T full seed 1" --seed 1
echo "=== $(date -Is) done${FAILED:+ FAILED:$FAILED}"
[ -z "$FAILED" ]
