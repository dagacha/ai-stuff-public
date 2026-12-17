#!/bin/bash
# Tests for lib-prod.sh and exl3/install-candidate.sh. Stubs only: no GPU, no systemd, no network.
#   bash configs/msi/pi-adapted-exl3/test-lib-prod.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
fails=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }

W=$(mktemp -d); mkdir -p "$W/bin" "$W/root/configs/msi/qwen38-exl3-canary" "$W/root/configs/msi/pi-adapted-exl3"
cp "$HERE/../qwen38-exl3-canary/production-units.sh" "$W/root/configs/msi/qwen38-exl3-canary/"
export STUB_LOG=$W/calls.log
cat > "$W/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$STUB_LOG"
case "$*" in
  *list-units*) for u in $STUB_ACTIVE; do echo "$u loaded active running x"; done ;;
  *is-active*) echo "${STUB_IS_ACTIVE:-active}" ;;
  *"start gemma.service"*) exit "${STUB_START_RC:-0}" ;;
esac
exit 0
EOF
cat > "$W/bin/curl" <<'EOF'
#!/bin/bash
exit "${STUB_CURL_RC:-0}"
EOF
printf '#!/bin/bash\nexit 0\n' > "$W/bin/sleep"
cat > "$W/root/configs/msi/switch-lane.sh" <<'STUB'
#!/bin/bash
[ -n "${BRIDGE:-}" ] || { echo "BRIDGE not set" >&2; exit 2; }
echo "switch-lane $*" >> "$STUB_LOG"
exit "${STUB_SWITCH_RC:-0}"
STUB
chmod +x "$W/bin/"*
lib() {  # run a snippet with the library and the stubs
  : > "$STUB_LOG"
  OUT=$(PATH="$W/bin:$PATH" ROOT="$W/root" BRIDGE=http://stub bash -c "source '$HERE/lib-prod.sh'; $1" 2>&1); RC=$?
}

echo "1 restore starts the lane that was active (vLLM Qwen3.8, not the EXL3 lane)"
STUB_ACTIVE=qwen38.service lib 'prod_stop; prod_restore'
check "exit 0" '[ $RC -eq 0 ]'
check "stopped qwen38.service" 'grep -q "systemctl --user stop qwen38.service" "$STUB_LOG"'
check "switched to qwen38" 'grep -qx "switch-lane qwen38" "$STUB_LOG"'
check "did not start the EXL3 lane" '! grep -q "qwen38-exl3" "$STUB_LOG"'

echo "1b no BRIDGE: the library fails before anything is stopped"
: > "$STUB_LOG"
OUT=$(PATH="$W/bin:$PATH" ROOT="$W/root" bash -c "source '$HERE/lib-prod.sh'; prod_stop; prod_restore" 2>&1); RC=$?
check "exit not 0" '[ $RC -ne 0 ]'
check "nothing stopped" '! grep -q "stop" "$STUB_LOG"'
check "the failure mentions BRIDGE" 'grep -q BRIDGE <<<"$OUT"'

echo "2 nothing was active: nothing is started"
STUB_ACTIVE= lib 'prod_stop; prod_restore'
check "exit 0" '[ $RC -eq 0 ]'
check "no start and no switch" '! grep -q "switch-lane\|start" "$STUB_LOG"'

echo "3 a failed restore gives a status that is not 0"
STUB_ACTIVE=qwen38-exl3.service STUB_SWITCH_RC=1 lib 'prod_stop; prod_restore'
check "exit not 0" '[ $RC -ne 0 ]'

echo "4 wait_ready: the endpoint answers, but our process is dead"
lib 'sleep 0 & wait $!; wait_ready $! http://stub'
check "exit not 0" '[ $RC -ne 0 ]'

echo "5 wait_ready: our process is alive and the endpoint answers"
lib '/bin/sleep 30 & p=$!; wait_ready $p http://stub; r=$?; kill $p; exit $r'
check "exit 0" '[ $RC -eq 0 ]'

echo "6 port_in_use"
STUB_CURL_RC=0 lib 'port_in_use http://stub'; check "a server answers -> 0" '[ $RC -eq 0 ]'
STUB_CURL_RC=7 lib 'port_in_use http://stub'; check "no server -> not 0" '[ $RC -ne 0 ]'

# ---------------- exl3/install-candidate.sh ----------------
ic_setup() {
  M=$(mktemp -d); LIVE=$M/ckpt; CAND=$M/ckpt-candidate
  mkdir -p "$LIVE" "$CAND"; echo old > "$LIVE/config.json"; echo new > "$CAND/config.json"
  printf 'MODEL_DIR=%s\n' "$LIVE" > "$W/root/configs/msi/qwen38-exl3-canary/pi-55-mtp-262k-vision.env"
  printf '#!/bin/bash\necho "promote $*" >> "$STUB_LOG"\nexit "${STUB_PROMOTE_RC:-0}"\n' > "$W/promote-stub.sh"
  : > "$STUB_LOG"
}
ic() {
  OUT=$(PATH="$W/bin:$PATH" PROMOTE_ROOT="$W/root" INSTALL_PROMOTE="$W/promote-stub.sh" bash "$HERE/exl3/install-candidate.sh" "$@" 2>&1); RC=$?
}

echo "7 install-candidate: good candidate"
ic_setup; ic
check "exit 0" '[ $RC -eq 0 ]'
check "production path has the new checkpoint" '[ "$(cat "$LIVE/config.json")" = new ]'
check "old checkpoint kept at a dated path" '[ "$(cat "$M"/ckpt.old-*/config.json)" = old ]'

echo "8 install-candidate: no candidate -> production is not stopped"
ic_setup; rm -rf "$CAND"; ic
check "exit not 0" '[ $RC -ne 0 ]'
check "no stop" '! grep -q "stop" "$STUB_LOG"'
check "production path not changed" '[ "$(cat "$LIVE/config.json")" = old ]'

echo "9 install-candidate: promote.sh fails -> old checkpoint back, service started"
ic_setup; STUB_PROMOTE_RC=1 ic
check "exit not 0" '[ $RC -ne 0 ]'
check "production path has the old checkpoint" '[ "$(cat "$LIVE/config.json")" = old ]'
check "candidate is a candidate again" '[ "$(cat "$CAND/config.json")" = new ]'
check "no dated copy left" '! ls -d "$M"/ckpt.old-* >/dev/null 2>&1'
check "service started after the swap back" '[ "$(tail -1 "$STUB_LOG")" = "systemctl --user start qwen38-exl3.service" ]'

echo "10 install-candidate: service was not active before -> not started after a failure"
ic_setup; STUB_IS_ACTIVE=inactive STUB_PROMOTE_RC=1 ic
check "exit not 0" '[ $RC -ne 0 ]'
check "production path has the old checkpoint" '[ "$(cat "$LIVE/config.json")" = old ]'
check "no start" '! grep -q "start qwen38-exl3.service" "$STUB_LOG"'

echo
if [ "$fails" -eq 0 ]; then echo "all lib-prod and install-candidate tests passed"; else echo "$fails check(s) FAILED"; exit 1; fi
