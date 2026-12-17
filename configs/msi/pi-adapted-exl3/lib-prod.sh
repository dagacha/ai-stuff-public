#!/bin/bash
# Shared by the runners that stop production for a test server (source this file).
#   prod_stop                 remember the production units that are active, then stop them
#   prod_restore              start the units that prod_stop found; status 0 only if all came back
#   port_in_use BASE_URL      status 0 if a server already answers on BASE_URL
#   wait_ready PID BASE_URL   wait until the process PID answers on BASE_URL (10 min); status 1 if
#                             the process is not alive, also when a different server answers
# Tests: bash test-lib-prod.sh (stubs).
LIB_ROOT=${ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}
# BRIDGE is required by switch-lane.sh (a cleanup on failure, a stop on success); a caller
# without it fails here, before any production unit is stopped. Keep it exported so the
# child switch-lane.sh sees the same value.
BRIDGE=${BRIDGE:?set BRIDGE to the bridge base URL of this box (e.g. http://<host>:8100)}
export BRIDGE
# shellcheck source=../qwen38-exl3-canary/production-units.sh
source "$LIB_ROOT/configs/msi/qwen38-exl3-canary/production-units.sh"
PROD_ACTIVE=

prod_stop() {
  PROD_ACTIVE=$(active_production_units)
  echo "production units active before the run: ${PROD_ACTIVE:-none}"
  local u
  for u in $PROD_ACTIVE; do systemctl --user stop "$u"; done
  sleep 8
}

prod_restore() {
  local u rc=0
  [ -n "$PROD_ACTIVE" ] || echo "no production unit was active before the run; nothing to start"
  for u in $PROD_ACTIVE; do
    echo "restoring $u"
    case "$u" in   # switch-lane.sh also waits for the bridge to be healthy
      qwen38-exl3.service) bash "$LIB_ROOT/configs/msi/switch-lane.sh" qwen38-exl3 || rc=1 ;;
      qwen38.service)      bash "$LIB_ROOT/configs/msi/switch-lane.sh" qwen38 || rc=1 ;;
      vllm.service)        bash "$LIB_ROOT/configs/msi/switch-lane.sh" thinkingcap || rc=1 ;;
      *)                   systemctl --user start "$u" || rc=1 ;;
    esac
  done
  return $rc
}

port_in_use() { curl -fsS -m 2 "$1/health" >/dev/null 2>&1; }

wait_ready() {
  local pid=$1 base=$2 i
  for i in $(seq 1 "${WAIT_READY_TRIES:-120}"); do
    kill -0 "$pid" 2>/dev/null || return 1
    if curl -fsS -m 2 "$base/health" >/dev/null 2>&1; then
      kill -0 "$pid" 2>/dev/null   # the answer counts only if our process is still alive
      return $?
    fi
    sleep 5
  done
  return 1
}
