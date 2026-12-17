#!/bin/bash
# Tests for gates.sh, teb-result.py and build-pack.sh.
# Stubs only: no GPU, no systemd, no docker, no network, no benchmark. Needs Linux (/proc).
#   bash configs/msi/inkling2-mini-pi-adapted/test-gates.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
fails=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }

W=$(mktemp -d); mkdir -p "$W/bin" "$W/st" "$W/runs" "$W/models" "$W/vb/.venv/bin" "$W/cfg"
export W STUB_LOG=$W/calls.log
OFFICIAL=$W/models/official.basalt; CAND=$W/models/candidate.basalt; : > "$OFFICIAL"; : > "$CAND"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/sleep"
printf '#!/bin/bash\necho 192.168.1.9\n' > "$W/bin/hostname"
printf '#!/bin/bash\necho "1 MiB"\n' > "$W/bin/smi"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/journalctl"

# ---- stub systemctl: the unit is a process with the pack in its command line ---------------------------------------
#   $W/st/default  the pack that the installed launcher serves without BASALT_PACK
#   $W/st/env      the value of BASALT_PACK in the manager environment (no file: not set)
#   $W/st/state    the state of inkling-basalt.service      $W/st/exl3  the state of qwen38-exl3.service
#   STUB_UNSET_RC  exit status of unset-environment (default 0); a status that is not 0 changes nothing
cat > "$W/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$STUB_LOG"
S=$W/st
case "$*" in
  *show-environment*) [ ! -f $S/env ] || echo "BASALT_PACK=$(cat $S/env)" ;;
  *"unset-environment BASALT_PACK"*) [ "${STUB_UNSET_RC:-0}" -eq 0 ] || exit "$STUB_UNSET_RC"; rm -f $S/env ;;
  *set-environment\ BASALT_PACK=*) a="$*"; v=${a##*BASALT_PACK=}; printf '%s' "$v" > $S/env ;;
  *"restart inkling-basalt.service"*)
    kill "$(cat $S/pid 2>/dev/null)" 2>/dev/null
    pack=$(cat $S/env 2>/dev/null || cat $S/default)
    python3 -c 'import time; time.sleep(600)' --model "$pack" >/dev/null 2>&1 &
    echo $! > $S/pid; echo active > $S/state; echo inactive > $S/exl3 ;;
  *"show -p MainPID"*) cat $S/pid 2>/dev/null || echo 0 ;;
  *"show -p Conflicts"*) echo "vllm.service shutdown.target qwen38-exl3.service qwen38.service" ;;
  *is-active*)
    case "$*" in *inkling-basalt*) st=$(cat $S/state) ;; *qwen38-exl3*) st=$(cat $S/exl3) ;; *) st=inactive ;; esac
    case "$*" in *" -q "*) ;; *) echo "$st" ;; esac
    [ "$st" = active ] || exit 3 ;;
esac
exit 0
EOF
# ---- stub curl -----------------------------------------------------------------------------------------------------
#   STUB_SMOKE  the answer to the smoke request (default OK)
cat > "$W/bin/curl" <<'EOF'
#!/bin/bash
case "$*" in
  *chat/completions*) echo "{\"choices\": [{\"message\": {\"content\": \"${STUB_SMOKE:-OK}\"}}], \"usage\": {\"completion_tokens\": 30}}" ;;
  *v1/models*) echo '{"data": [{"id": "inkling-2-mini-basalt", "status": {"value": "loaded"}, "meta": {"n_ctx": 262144}}]}' ;;
esac
exit 0
EOF
# ---- stub tool-eval-bench: writes the JSON of one run ----------------------------------------------------------------
#   STUB_TEB_EXCLUDE  "full" or "hm2" (the second Hard Mode trial): that run has a scenario that a timeout
#                     removed from the score. The exit status is 0, as with tool-eval-bench 2.5.1.dev14.
#   STUB_SWITCH=1     at the first run, an operator switches to the EXL3 lane (Conflicts= stops this unit)
cat > "$W/bin/teb" <<'EOF'
#!/bin/bash
echo "teb $*" >> "$STUB_LOG"
json=; hm=; trials=
while [ $# -gt 0 ]; do
  case "$1" in --json-file) json=$2; shift ;; --trials) trials=$2; shift ;; --hardmode-only) hm=1 ;; esac
  shift
done
if [ -n "${STUB_SWITCH:-}" ] && [ ! -f $W/st/switched ]; then
  : > $W/st/switched; echo "OPERATOR SWITCH" >> "$STUB_LOG"
  kill "$(cat $W/st/pid)" 2>/dev/null; rm -f $W/st/pid; echo inactive > $W/st/state; echo active > $W/st/exl3
fi
which=full
if [ -n "$hm" ]; then n=$(($(cat $W/st/hm 2>/dev/null || echo 0) + 1)); echo $n > $W/st/hm; which=hm$n; fi
EXCLUDED=0; [ -n "$trials" ] || [ "${STUB_TEB_EXCLUDE:-}" != "$which" ] || EXCLUDED=1
EXCLUDED=$EXCLUDED TRIALS=$trials python3 - "$json" <<'PY'
import json, os, sys
ids = ["TC-70", "TC-71", "TC-72"]
res = [{"scenario_id": i, "status": "pass", "points": 2} for i in ids]
scores = {"final_score": 77, "scenario_results": res}
if os.environ["EXCLUDED"] == "1":
    res[1].update(status="fail", points=0, failure_kind="timeout")
    scores.update(final_score=100, excluded_scenarios=["TC-71"], completion_rate=66.7)
d = {"final_score": scores["final_score"], "status": "completed", "total_scenarios": 3, "safety_warnings": [],
     "deployability": 80, "responsiveness": 90, "config": {"scenario_count": 3, "scenario_ids": ids}, "scores": scores}
if os.environ["TRIALS"]:  # a --trials run: the file has the last trial and the statistics, as tool-eval-bench writes it
    d["trial_statistics"] = {"trials": int(os.environ["TRIALS"]), "final_score_mean": 77}
json.dump(d, open(sys.argv[1], "w"))
PY
EOF
# ---- stub vulcanbench and docker -------------------------------------------------------------------------------------
# vulcanbench makes its session directories with tempfile, thus below TMPDIR. The stub records TMPDIR.
# docker: "other1" runs from the start. After vulcanbench started, "own1" (session directory of this run)
# and "other2" (a job of somebody else that started later) run too.
cat > "$W/vb/.venv/bin/vulcanbench" <<'EOF'
#!/bin/bash
echo "vulcanbench $*" >> "$STUB_LOG"; echo "${TMPDIR:-/tmp}" > $W/st/vbtmp; echo "pass@1 3/3"
EOF
cat > "$W/bin/docker" <<'EOF'
#!/bin/bash
case "$1" in
  ps) echo other1; [ ! -f $W/st/vbtmp ] || { echo own1; echo other2; } ;;
  inspect) case "${!#}" in own1) echo "$(cat $W/st/vbtmp)/vb-pi-session-abc" ;; *) echo "/tmp/vb-pi-session-zzz" ;; esac ;;
  kill) echo "docker $*" >> "$STUB_LOG" ;;
esac
exit 0
EOF
chmod +x "$W/bin/"* "$W/vb/.venv/bin/vulcanbench"

setup() {  # setup SERVED DEFAULT: the unit serves SERVED; the installed launcher serves DEFAULT at its next restart
  kill "$(cat "$W/st/pid" 2>/dev/null)" 2>/dev/null
  rm -f "$W"/st/* "$W"/runs/*; : > "$STUB_LOG"
  echo "$1" > "$W/st/default"; PATH="$W/bin:$PATH" systemctl --user restart inkling-basalt.service
  echo "$2" > "$W/st/default"; : > "$STUB_LOG"
}
gates() {  # gates [VAR=value ...]: run gates.sh with the stubs
  env PATH="$W/bin:$PATH" R="$W/runs" TEB="$W/bin/teb" SMI="$W/bin/smi" VB="$W/vb" CFG="$W/cfg" \
    BASALT_HOME="$W" PACK="$CAND" SUITES=v1 "$@" bash "$HERE/gates.sh"; RC=$?
  LOG=$(cat "$W/runs/pi-adapted-basalt-gates.log" 2>/dev/null)
}
served() { tr '\0' ' ' < "/proc/$(cat "$W/st/pid" 2>/dev/null)/cmdline" 2>/dev/null; }
calls() { grep -c -- "$1" "$STUB_LOG"; }

echo "gates.sh: all checks pass"
setup "$OFFICIAL" "$OFFICIAL"; gates
check "exit status 0" '[ $RC -eq 0 ]'
check "production serves the first pack again" 'served | grep -qF "$OFFICIAL"'
check "BASALT_PACK is not in the manager environment" '[ ! -f "$W/st/env" ]'
check "the full run and each Hard Mode trial are one run" '[ "$(calls "^teb run")" -eq 4 ] && ! grep -q -- "--trials" "$STUB_LOG"'
check "the log labels each Hard Mode trial and the mean" 'grep -q "teb hm trial 3: final 77 deploy 80" <<<"$LOG" && grep -q "teb hm: mean 77.0 over 3 trials" <<<"$LOG"'
check "only the container of this run is stopped" '[ "$(calls "^docker kill")" -ge 1 ] && ! grep "^docker kill" "$STUB_LOG" | grep -qv "own1$"'

echo "gates.sh: the promoted launcher is installed already, the smoke check fails"
setup "$OFFICIAL" "$CAND"; gates STUB_SMOKE=NO
check "exit status is not 0" '[ $RC -ne 0 ]'
check "production serves the first pack again" 'served | grep -qF "$OFFICIAL"'

echo "gates.sh: unset-environment fails"
setup "$OFFICIAL" "$OFFICIAL"; gates STUB_UNSET_RC=1 SKIP="teb vulcan"
check "exit status is not 0" '[ $RC -ne 0 ]'
check "production serves the first pack again" 'served | grep -qF "$OFFICIAL"'
check "the log names the failed step" 'grep -q "FAILED:.*restore-environment" <<<"$LOG"'

echo "gates.sh: an operator switches to the EXL3 lane during the run"
setup "$OFFICIAL" "$OFFICIAL"; gates STUB_SWITCH=1
check "exit status is not 0" '[ $RC -ne 0 ]'
check "no restart of the unit after the switch" '! sed -n "/OPERATOR SWITCH/,\$p" "$STUB_LOG" | grep -q "restart inkling-basalt"'
check "the EXL3 lane stays active" '[ "$(cat "$W/st/exl3")" = active ]'
check "BASALT_PACK is not in the manager environment" '[ ! -f "$W/st/env" ]'

echo "gates.sh: SKIP=vulcan after an earlier VulcanBench run"
setup "$OFFICIAL" "$OFFICIAL"; echo stale > "$W/runs/pi-adapted-basalt-containers.before"; gates SKIP="teb vulcan"
check "exit status 0" '[ $RC -eq 0 ]'
check "no container is stopped" '[ "$(calls "^docker kill")" -eq 0 ]'

echo "gates.sh: tool-eval-bench exits 0 with a scenario excluded from the score"
setup "$OFFICIAL" "$OFFICIAL"; gates STUB_TEB_EXCLUDE=full SKIP=vulcan
check "full run: the check fails" '[ $RC -ne 0 ] && grep -q "FAILED:.*teb-full" <<<"$LOG"'
check "full run: the score 100 is not shown as a result" '! grep -q "teb full: final 100" <<<"$LOG"'
setup "$OFFICIAL" "$OFFICIAL"; gates STUB_TEB_EXCLUDE=hm2 SKIP=vulcan
check "second Hard Mode trial: the check fails" '[ $RC -ne 0 ] && grep -q "FAILED:.*teb-hm3" <<<"$LOG"'
check "second Hard Mode trial: no mean" '! grep -q "teb hm: mean" <<<"$LOG"'

echo "gates.sh: the candidate is a hard link to the pack that production serves"
ln "$OFFICIAL" "$W/models/link.basalt"
setup "$OFFICIAL" "$OFFICIAL"; gates PACK="$W/models/link.basalt" SKIP="teb vulcan"
check "exit status is not 0" '[ $RC -ne 0 ]'
check "no restart of the unit" '[ "$(calls "restart inkling-basalt")" -eq 0 ]'

echo "build-pack.sh: the work directory has the merge of an earlier build"
#   STUB_CONVERT_RC  exit status of the converter (default 0)
E=$W/engine; mkdir -p "$E/.venv/bin" "$E/models" "$W/work/merged"; touch "$W/work/merged/old"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/hf"; printf '#!/bin/bash\necho stub\n' > "$W/bin/git"
cat > "$E/.venv/bin/python" <<'EOF'
#!/bin/bash
case "$1" in
  *merge-lora.py) [ -z "$(ls -A "$4" 2>/dev/null)" ] || { echo "$4 is not empty"; exit 1; }; mkdir -p "$4"; touch "$4/new" ;;
  *convert.py) [ -e "$3/new" ] || exit 1; [ "${STUB_CONVERT_RC:-0}" -eq 0 ] || exit "$STUB_CONVERT_RC"; touch "$5" ;;
esac
EOF
chmod +x "$W/bin/hf" "$W/bin/git" "$E/.venv/bin/python"
pack() { env PATH="$W/bin:$PATH" HOME="$W" BASALT_HOME="$E" WORK="$W/work" "$@" bash "$W/build-pack.sh" >/dev/null 2>&1; RC=$?; }
# build-pack.sh puts the real hf first in PATH: the copy has the stub directory there.
sed "s|^export PATH=.*|export PATH=$W/bin:\$PATH|" "$HERE/build-pack.sh" > "$W/build-pack.sh"
pack STUB_CONVERT_RC=1
check "the converter fails: exit status is not 0" '[ $RC -ne 0 ]'
pack
check "the next try builds the pack for the selected engine" '[ $RC -eq 0 ] && [ -e "$E/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt" ]'
check "only the earlier merge stays in the work directory" '[ "$(ls "$W/work")" = merged ] && [ -e "$W/work/merged/old" ]'

kill "$(cat "$W/st/pid" 2>/dev/null)" 2>/dev/null; rm -rf "$W"
echo; if [ $fails -eq 0 ]; then echo "all tests passed"; else echo "$fails test(s) FAILED"; fi
[ $fails -eq 0 ]
