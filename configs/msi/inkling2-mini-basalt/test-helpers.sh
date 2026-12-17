#!/bin/bash
# Tests for build-057.sh, teb-057.sh, ab-teb.sh, ab-scen.sh, ../switch-lane.sh and ../serve-inkling-basalt.sh.
# Stubs only: no GPU, no systemd, no network, no benchmark.
#   bash configs/msi/inkling2-mini-basalt/test-helpers.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
fails=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }

W=$(mktemp -d); mkdir -p "$W/bin" "$W/runs"
export STUB_LOG=$W/calls.log
printf '#!/bin/bash\nexit 0\n' > "$W/bin/sleep"

# ---- stub tool-eval-bench: writes a log with scenario_result lines and a JSON file -------------------------------
#   STUB_TEB_RC      exit status (default 0); a status that is not 0 writes no JSON
#   STUB_TEB_GRADED  scenario IDs to grade (default: the --scenarios list, or TC-70 TC-71)
#   STUB_TEB_SCORE / STUB_TEB_MEAN  final_score and trial_statistics.final_score_mean
cat > "$W/bin/teb" <<'EOF'
#!/bin/bash
echo "teb $*" >> "$STUB_LOG"
json=; scen=; trials=
while [ $# -gt 0 ]; do
  case "$1" in
    --json-file) json=$2; shift ;;
    --trials) trials=$2; shift ;;
    --scenarios) shift; while [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; do scen="$scen $1"; shift; done; continue ;;
  esac
  shift
done
[ "${STUB_TEB_RC:-0}" -eq 0 ] || exit "$STUB_TEB_RC"
for id in ${STUB_TEB_GRADED-${scen:-TC-70 TC-71}}; do
  echo "{\"event\": \"scenario_result\", \"scenario_id\": \"$id\", \"status\": \"pass\", \"points\": 2}"
done
stats=null
[ -z "$trials" ] || stats="{\"trials\": $trials, \"final_score_mean\": ${STUB_TEB_MEAN:-50}}"
echo "{\"final_score\": ${STUB_TEB_SCORE:-77}, \"safety_warnings\": [], \"status\": \"completed\", \"trial_statistics\": $stats}" > "$json"
EOF
# ---- stub systemctl and curl for switch-lane.sh ------------------------------------------------------------------
#   STUB_HEALTH  HTTP status of the bridge /health (default 200)   STUB_CHAT_RC  status of the completion request
cat > "$W/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$STUB_LOG"
case "$*" in *is-active*) echo inactive ;; *"show -p MainPID"*) echo 0 ;; esac
exit 0
EOF
cat > "$W/bin/curl" <<'EOF'
#!/bin/bash
echo "curl $*" >> "$STUB_LOG"
case "$*" in
  *chat/completions*) [ "${STUB_CHAT_RC:-0}" -eq 0 ] || exit "$STUB_CHAT_RC"
                      echo '{"choices": [{"message": {"content": "OK"}}], "usage": {"completion_tokens": 3}}' ;;
  *v1/models*) echo '{"data": [{"id": "stub-model"}]}' ;;
  *health*) printf '%s' "${STUB_HEALTH:-200}" ;;
esac
exit 0
EOF
chmod +x "$W/bin/"*
run() {  # run SCRIPT ARGS...: with the stubs first in PATH
  : > "$STUB_LOG"
  OUT=$(PATH="$W/bin:$PATH" R="$W/runs" TEB="$W/bin/teb" BRIDGE="${BRIDGE:-http://stub:8100}" bash "$@" 2>&1); RC=$?
}

echo "1 teb-057.sh: a failed run does not print the scores of an earlier run"
rm -rf "$W/runs"; mkdir -p "$W/runs"
run "$HERE/teb-057.sh"
check "first run: exit 0" '[ $RC -eq 0 ]'
check "first run: prints the mean of the three trials (50), not the last trial (77)" 'grep -q "teb hm3 .*mean 50 over 3 trials" "$W/runs/basalt057-teb.log"'
: > "$W/runs/basalt057-teb.log"
STUB_TEB_RC=3 run "$HERE/teb-057.sh"
check "failed run: exit status is not 0" '[ $RC -ne 0 ]'
check "failed run: prints no score" '! grep -q "final 77" "$W/runs/basalt057-teb.log"'

echo "2 ab-teb.sh: the same tag runs the benchmark again"
rm -rf "$W/runs"; mkdir -p "$W/runs"
run "$HERE/ab-teb.sh" new
check "first run: exit 0" '[ $RC -eq 0 ]'
check "first run: 6 benchmark runs" '[ "$(grep -c "^teb run" "$STUB_LOG")" -eq 6 ]'
STUB_TEB_SCORE=11 run "$HERE/ab-teb.sh" new
check "second run with the same tag: 6 benchmark runs" '[ "$(grep -c "^teb run" "$STUB_LOG")" -eq 6 ]'
check "second run: prints the new score (11), not the old one (77)" 'echo "$OUT" | grep -q "final 11" && ! echo "$OUT" | grep -q "final 77"'
STUB_TEB_RC=3 run "$HERE/ab-teb.sh" new
check "failed run: exit status is not 0" '[ $RC -ne 0 ]'
check "failed run: prints no score" '! echo "$OUT" | grep -q "final "'

echo "3 ab-scen.sh: each requested scenario must have a grade"
rm -rf "$W/runs"; mkdir -p "$W/runs"
run "$HERE/ab-scen.sh" new "TC-42 TC-81"
check "all graded: exit 0" '[ $RC -eq 0 ]'
check "all graded: the Hard Mode pool is on" 'grep -q -- "--hardmode" "$STUB_LOG"'
check "all graded: prints the two grades" 'echo "$OUT" | grep -q "TC-42:2 TC-81:2"'
first=$(ls "$W/runs")
run "$HERE/ab-scen.sh" new "TC-12"
check "a second sweep keeps the files of the first" '[ -n "$first" ] && [ -e "$W/runs/$first" ] && [ "$(ls "$W/runs" | wc -l)" -eq 2 ]'
STUB_TEB_GRADED="TC-42" run "$HERE/ab-scen.sh" new "TC-42 TC-81"
check "one scenario not graded: exit status is not 0" '[ $RC -ne 0 ]'
check "one scenario not graded: names it" 'echo "$OUT" | grep -q "TC-81"'
STUB_TEB_RC=3 run "$HERE/ab-scen.sh" new "TC-42"
check "benchmark fails: exit status is not 0" '[ $RC -ne 0 ]'

echo "4 switch-lane.sh: the Basalt lane stops first, and a completion must pass"
run "$HERE/../switch-lane.sh" qwen38-exl3
check "exit 0" '[ $RC -eq 0 ]'
check "stops inkling-basalt.service" 'grep -q "systemctl --user stop inkling-basalt.service" "$STUB_LOG"'
check "the stop is before the start" '[ "$(grep -n "stop inkling-basalt.service" "$STUB_LOG" | cut -d: -f1)" -lt "$(grep -n "start qwen38-exl3.service" "$STUB_LOG" | cut -d: -f1)" ]'
check "sends a completion through the bridge" 'grep -q "chat/completions" "$STUB_LOG"'
STUB_CHAT_RC=22 run "$HERE/../switch-lane.sh" qwen38-exl3
check "health 200 but no completion: exit status is not 0" '[ $RC -ne 0 ]'
run "$HERE/../switch-lane.sh" inkling-basalt
check "inkling-basalt is a lane: exit 0 and the unit starts" '[ $RC -eq 0 ] && grep -q "start inkling-basalt.service" "$STUB_LOG"'

echo "5 build-057.sh: a failed step is a failed build"
cat > "$W/bin/git" <<'EOF'
#!/bin/bash
case "$1" in clone) mkdir -p "${@: -1}/.git"; [ -n "${STUB_UV_TAG:-}" ] || touch "${@: -1}/requirements.txt" ;; rev-parse|describe|log) echo stub ;; esac
exit 0
EOF
cat > "$W/bin/hf" <<'EOF'
#!/bin/bash
[ "${STUB_HF_RC:-0}" -eq 0 ] || exit "$STUB_HF_RC"
touch "models/$3"
EOF
cat > "$W/bin/python3" <<'EOF'
#!/bin/bash
mkdir -p .venv/bin; printf '#!/bin/bash\n[ -e requirements.txt ]\n' > .venv/bin/pip; cp .venv/bin/pip .venv/bin/python; chmod +x .venv/bin/*
EOF
cat > "$W/bin/cmake" <<'EOF'
#!/bin/bash
case "$*" in *--build*) [ "${STUB_BUILD_RC:-0}" -eq 0 ] || exit "$STUB_BUILD_RC"; mkdir -p bin; touch bin/basalt; chmod +x bin/basalt
  [ "${STUB_UV_TAG:-}" != env ] || { mkdir -p .venv/bin; touch .venv/bin/python; chmod +x .venv/bin/python; } ;;
  # "cached": build/ has BASALT_PYTHON_ENV=OFF and .venv is bare. Only an explicit ON makes the build sync it.
  *) [ "${STUB_UV_TAG:-}" != cached ] || { mkdir -p .venv/bin; touch .venv/bin/python; chmod +x .venv/bin/python
       case "$*" in *-DBASALT_PYTHON_ENV=ON*) touch .venv/.basalt-synced ;; esac; } ;; esac
exit 0
EOF
cat > "$W/bin/pgrep" <<'EOF'
#!/bin/bash
exit "${STUB_PGREP_RC:-1}"
EOF
chmod +x "$W/bin/"*
build() { rm -rf "$W/b"; OUT=$(PATH="$W/bin:$PATH" BASALT_BUILD_DIR="$W/b" DL_LOG="$W/dl.log" bash "$HERE/build-057.sh" 2>&1); RC=$?; }
build
check "all steps pass: exit 0 and BUILD_DONE" '[ $RC -eq 0 ] && echo "$OUT" | grep -q BUILD_DONE'
STUB_UV_TAG=env build
check "no requirements.txt (0.8.0), the build makes .venv: exit 0 and BUILD_DONE" '[ $RC -eq 0 ] && echo "$OUT" | grep -q BUILD_DONE'
STUB_UV_TAG=noenv build
check "no requirements.txt and no .venv after the build: exit status is not 0, names .venv" '[ $RC -ne 0 ] && echo "$OUT" | grep -q "no .venv"'
STUB_UV_TAG=cached build
check "a build directory with the Python sync off: the sync is on again" '[ $RC -eq 0 ] && [ -e "$W/b/.venv/.basalt-synced" ]'
STUB_HF_RC=1 build
check "download fails: exit status is not 0, no BUILD_DONE" '[ $RC -ne 0 ] && ! echo "$OUT" | grep -q BUILD_DONE'
STUB_BUILD_RC=2 build
check "build fails: exit status is not 0, no BUILD_DONE" '[ $RC -ne 0 ] && ! echo "$OUT" | grep -q BUILD_DONE'
PACK_SHA256=0000 build
check "checksum fails: exit status is not 0, no BUILD_DONE" '[ $RC -ne 0 ] && ! echo "$OUT" | grep -q BUILD_DONE'
STUB_PGREP_RC=0 build
check "the directory is the one that serves: refuses" '[ $RC -ne 0 ] && echo "$OUT" | grep -qi "serves" && [ ! -e "$W/b" ]'

echo "6 serve-inkling-basalt.sh: the request monitor is not on the API port"
E=$W/engine; mkdir -p "$E/bin" "$E/serve" "$E/models"
printf '#!/bin/bash\necho "ARGS $*"\n' > "$E/bin/basalt"; chmod +x "$E/bin/basalt"
serve() { OUT=$(BASALT_HOME="$E" bash "$HERE/../serve-inkling-basalt.sh" 2>&1); RC=$?; }
serve
check "no pack: exit status is not 0, the hint builds the pack for the selected engine" '[ $RC -ne 0 ] && echo "$OUT" | grep -q "BASALT_HOME=$E bash [^ ]*build-pack.sh"'
touch "$E/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt"
serve
check "a build without the monitor (0.5.7): starts without --web-port" '[ $RC -eq 0 ] && echo "$OUT" | grep -q "^ARGS serve" && ! echo "$OUT" | grep -q -- "--web-"'
touch "$E/serve/monitor.py"
serve
check "a build with the monitor (0.8.0): the monitor has its own loopback port" 'echo "$OUT" | grep -q -- "--port 8101 --web-host 127.0.0.1 --web-port 8104"'

rm -rf "$W"
if [ $fails -eq 0 ]; then echo "ALL OK"; else echo "$fails FAILED"; fi
exit $((fails > 0))
