#!/usr/bin/env bash
# The other 19 v3 tasks, effort high, VULCANBENCH_ECHO_REASONING=1.
# Corrected after the run (PR 170 review): logs the real exit status and exits nonzero after a failed step.
# The version that made these receipts is in commit c306e8a.
# A scored miss is a result, not a failure: --fail-under 0 fails only an errored or skipped run.
FAILED=0
D=$(dirname "$(readlink -f "$0")"); cd ~/VulcanBench; source .venv/bin/activate
M=DeepSeek-V4.1-Flash-1214; URL=http://10.10.0.2:8899; N=dgx@10.10.0.2; P=dgx@10.10.2.2
avail() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$1" "awk '/MemAvail/{print int(\$2/1024)}' /proc/meminfo"; }
( while :; do echo "$(date -Is) gn100=$(avail $N) gx10=$(avail $P)"; sleep 15; done > $D/mem.log ) & MEM=$!; trap 'kill $MEM' EXIT
export VULCANBENCH_ECHO_REASONING=1
export OPENAI_BASE_URL=$URL/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'
for t in oss-chi-readfrom-tee-doublecount oss-cobra-noduplicateargs oss-hono-client-header-merge oss-hono-request-bytes oss-itertools-strip-prefix oss-jiff-date-day-lt1 oss-jiff-signdur-panic oss-jiff-strftime-negpad oss-more-itertools-interleave-empty oss-networkx-leiden-communities oss-packaging-range-prerelease-policy oss-pennylane-trotter-fragmented oss-pflag-uintslice-hex oss-semver-inc-dotted-prerelease oss-semver-truncate oss-semver-xrange-order oss-sqlglot-canonicalize-internal-names oss-zod-invert-codec oss-zod-proto-catchall ; do
  curl -sf -m 10 $URL/health >/dev/null || { echo "$(date -Is) ABORT before $t: server down" >> $D/steps.log; exit 1; }
  echo "$(date -Is) START $t" >> $D/steps.log
  vulcanbench run --task $t --tasks-root tasks/v3 --model openai:$M --no-judges --fail-under 0 > $D/$t.log 2>&1; rc=$?; [ $rc = 0 ] || FAILED=1
  echo "$(date -Is) END $t rc=$rc $(grep -oE 'total=[0-9.]+|pass@1=[0-9.]+|functional[=:] ?[0-9.]+' $D/$t.log | head -3 | tr '\n' ' ')" >> $D/steps.log
done
echo "$(date -Is) ALL DONE failed=$FAILED" >> $D/steps.log
exit $FAILED
