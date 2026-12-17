#!/bin/bash
# Maintenance window for the Inkling pilot on the MSI. This is the only script here that touches production.
#   check the pilot's inputs -> stop the active production lane -> pilot.sh (to a deadline) -> cleanup
#   -> restore the lane that was active (ALWAYS, via trap: also after an error, the deadline or a cancel)
# Required: BRIDGE (the lib-prod restore call needs it before anything is stopped)
#   systemd-run --user --unit inkling-window --collect bash <repo>/configs/msi/inkling2-mini-strata/window.sh
# Env: BUDGET_MIN=120 (the window, from the stop to the start of the restore), RESERVE_MIN=10 (kept for cleanup),
#      BUDGET_S (the pilot's time in seconds; default (BUDGET_MIN - RESERVE_MIN) * 60), RUNS, PILOT, ROOT.
# Tests: bash test-window.sh (stubs).
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export ROOT=${ROOT:-$(cd "$HERE/../../.." && pwd)}
PILOT=${PILOT:-$HERE/pilot.sh}
BUDGET_S=${BUDGET_S:-$(( (${BUDGET_MIN:-120} - ${RESERVE_MIN:-10}) * 60 ))}
export RUN=${RUNS:-$HOME/runs}/inkling-$(date +%Y%m%d-%H%M%S)
mkdir -p "$RUN" || exit 1
source "$HERE/../pi-adapted-exl3/lib-prod.sh" || exit 1
log() { echo "=== $(date -Is) window: $*" | tee -a "$RUN/window.log"; }

bash "$PILOT" --check || { log "the check failed; production was not touched"; exit 1; }

CHILD=
finish() {
  local rc=$?
  trap '' TERM INT
  [ -n "$CHILD" ] && kill "$CHILD" 2>/dev/null && wait "$CHILD" 2>/dev/null
  bash "$PILOT" --cleanup || log "cleanup failed"
  log "restoring production"
  prod_restore >> "$RUN/window.log" 2>&1 || { log "RESTORE FAILED"; [ $rc -ne 0 ] || rc=1; }
  log "exit rc=$rc"
  exit $rc
}
trap finish EXIT
trap 'exit 143' TERM INT
prod_stop >> "$RUN/window.log" 2>&1
log "production stopped; the pilot has ${BUDGET_S}s"
export DEADLINE=$(( $(date +%s) + BUDGET_S ))
# timeout stops the pilot and its children at the deadline. In the background, so that a TERM reaches the trap at once.
timeout -k 60 "$BUDGET_S" bash "$PILOT" &
CHILD=$!
wait $CHILD; rc=$?
CHILD=
log "pilot rc=$rc (124 = stopped at the deadline)"
exit $rc
