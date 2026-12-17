#!/bin/bash
# Tests for window.sh (production stop and restore around the pilot) and fetch.sh (downloads fail closed).
# Stubs only: no GPU, no systemd, no network.
#   bash configs/msi/inkling2-mini-strata/test-window.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
fails=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }

W=$(mktemp -d); mkdir -p "$W/bin" "$W/root/configs/msi/qwen38-exl3-canary" "$W/runs"
cp "$HERE/../qwen38-exl3-canary/production-units.sh" "$W/root/configs/msi/qwen38-exl3-canary/"
export STUB_LOG=$W/calls.log
cat > "$W/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$STUB_LOG"
case "$*" in *list-units*) for u in $STUB_ACTIVE; do echo "$u loaded active running x"; done ;; esac
exit 0
EOF
printf '#!/bin/bash\nexit 0\n' > "$W/bin/sleep"
cat > "$W/root/configs/msi/switch-lane.sh" <<'STUB'
#!/bin/bash
[ -n "${BRIDGE:-}" ] || { echo "BRIDGE not set" >&2; exit 2; }
echo "switch-lane $*" >> "$STUB_LOG"
exit "${STUB_SWITCH_RC:-0}"
STUB
chmod +x "$W/root/configs/msi/switch-lane.sh"
cat > "$W/pilot" <<'EOF'
#!/bin/bash
echo "pilot ${1:-run}" >> "$STUB_LOG"
case "${1:-run}" in
  --check) exit "${STUB_CHECK_RC:-0}" ;;
  --cleanup) exit 0 ;;
esac
[ -n "${STUB_PILOT_HANG:-}" ] && /bin/sleep 30
exit "${STUB_PILOT_RC:-0}"
EOF
chmod +x "$W/bin/"* "$W/pilot"
window() {  # run window.sh with the stubs
  : > "$STUB_LOG"
  OUT=$(PATH="$W/bin:$PATH" ROOT="$W/root" RUNS="$W/runs" PILOT="$W/pilot" BRIDGE=http://stub bash "$HERE/window.sh" 2>&1); RC=$?
}
order() { grep -n "$1" "$STUB_LOG" | head -1 | cut -d: -f1; }

echo "1 the pilot passes: stop, pilot, cleanup, restore of the lane that was active"
STUB_ACTIVE=qwen38-exl3.service window
check "exit 0" '[ $RC -eq 0 ]'
check "checked before the stop" '[ "$(order "pilot --check")" -lt "$(order "stop qwen38-exl3.service")" ]'
check "stopped before the pilot" '[ "$(order "stop qwen38-exl3.service")" -lt "$(order "pilot run")" ]'
check "cleanup before the restore" '[ "$(order "pilot --cleanup")" -lt "$(order "switch-lane qwen38-exl3")" ]'

echo "1b no BRIDGE: window.sh fails before anything is stopped"
: > "$STUB_LOG"
OUT=$(PATH="$W/bin:$PATH" ROOT="$W/root" RUNS="$W/runs" PILOT="$W/pilot" bash "$HERE/window.sh" 2>&1); RC=$?
check "exit not 0" '[ $RC -ne 0 ]'
check "nothing stopped" '! grep -q "stop\|pilot run\|switch-lane" "$STUB_LOG"'

echo "2 the check fails: production is not touched"
STUB_ACTIVE=qwen38-exl3.service STUB_CHECK_RC=1 window
check "exit not 0" '[ $RC -ne 0 ]'
check "no stop, no pilot run, no restore" '! grep -q "stop\|pilot run\|switch-lane" "$STUB_LOG"'

echo "3 the pilot fails: production is restored"
STUB_ACTIVE=qwen38-exl3.service STUB_PILOT_RC=1 window
check "exit not 0" '[ $RC -ne 0 ]'
check "restored" 'grep -qx "switch-lane qwen38-exl3" "$STUB_LOG"'

echo "4 the pilot runs past the deadline: it is stopped and production is restored"
t0=$(date +%s)
STUB_ACTIVE=qwen38-exl3.service STUB_PILOT_HANG=1 BUDGET_S=2 window
check "exit not 0" '[ $RC -ne 0 ]'
check "ended at the deadline" '[ $(( $(date +%s) - t0 )) -lt 20 ]'
check "cleanup, then restore" '[ "$(order "pilot --cleanup")" -lt "$(order "switch-lane qwen38-exl3")" ]'

echo "5 the window is cancelled (TERM): production is restored"
: > "$STUB_LOG"
STUB_ACTIVE=qwen38-exl3.service STUB_PILOT_HANG=1 PATH="$W/bin:$PATH" ROOT="$W/root" RUNS="$W/runs" PILOT="$W/pilot" BRIDGE=http://stub bash "$HERE/window.sh" >/dev/null 2>&1 &
wpid=$!
for i in $(seq 1 50); do grep -q "pilot run" "$STUB_LOG" && break; /bin/sleep 0.2; done
kill -TERM $wpid; wait $wpid; RC=$?
check "exit not 0" '[ $RC -ne 0 ]'
check "restored" 'grep -qx "switch-lane qwen38-exl3" "$STUB_LOG"'

echo "6 another lane was active: that lane is restored"
STUB_ACTIVE=qwen38.service window
check "switched to qwen38" 'grep -qx "switch-lane qwen38" "$STUB_LOG"'
check "did not start the EXL3 lane" '! grep -q "qwen38-exl3" "$STUB_LOG"'

echo "7 the restore fails: status is not 0"
STUB_ACTIVE=qwen38-exl3.service STUB_SWITCH_RC=1 window
check "exit not 0" '[ $RC -ne 0 ]'

echo "8 fetch.sh: a failed download gives no SETUP_OK"
printf '#!/bin/bash\nexit 22\n' > "$W/bin/curl"; chmod +x "$W/bin/curl"
mkdir -p "$W/ink"; touch "$W/ink/SETUP_OK"
PATH="$W/bin:$PATH" INKLING_HOME="$W/ink" bash "$HERE/fetch.sh" >/dev/null 2>&1; RC=$?
check "exit not 0" '[ $RC -ne 0 ]'
check "no SETUP_OK (the old one is removed)" '[ ! -e "$W/ink/SETUP_OK" ]'

echo "9 fetch.sh: a file with a wrong SHA-256 gives no SETUP_OK"
cat > "$W/bin/curl" <<'EOF'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = -o ] && { echo wrong > "$2"; exit 0; }; shift; done
EOF
PATH="$W/bin:$PATH" INKLING_HOME="$W/ink" bash "$HERE/fetch.sh" >/dev/null 2>&1; RC=$?
check "exit not 0" '[ $RC -ne 0 ]'
check "no SETUP_OK" '[ ! -e "$W/ink/SETUP_OK" ]'

rm -rf "$W"
[ $fails -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
