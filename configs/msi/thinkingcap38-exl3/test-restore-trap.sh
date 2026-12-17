#!/bin/bash
# Stub test for the restore trap of run-canary.sh: BRIDGE is required before any
# stop, and the qwen38-exl3 lane is restored through switch-lane.sh on exit.
# Stubs: no systemd, no GPU, no loopback. No network.
#   bash configs/msi/thinkingcap38-exl3/test-restore-trap.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
fails=0
check() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1 (got: $3)"; fails=$((fails + 1)); fi; }
check_nonzero() { if [ "$2" != "0" ]; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }

W=$(mktemp -d); mkdir -p "$W/bin" "$W/home/runs"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/sleep"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/systemctl"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/pkill"
printf '#!/bin/bash\nexit 1\n' > "$W/bin/curl"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/nvidia-smi"
cat > "$W/switch-lane.sh" <<'EOF'
#!/bin/bash
echo "$*" >> "$SWITCH_STUB_LOG"
exit 0
EOF
chmod +x "$W/bin/"* "$W/switch-lane.sh"
export HOME="$W/home" STUB_LOG="$W/stub.log" SWITCH_STUB_LOG="$W/stub.log"

echo "1 run-canary.sh without BRIDGE: fails fast, never stops anything"
PATH="$W/bin:$PATH" SWITCH_LANE="$W/switch-lane.sh" bash "$HERE/run-canary.sh" >"$W/out" 2>&1; RC=$?
check_nonzero "exit not 0" "$RC"
check "failure message mentions BRIDGE" 'BRIDGE' "$(grep -o 'BRIDGE' "$W/out" | head -1)"
check "switch-lane.sh not invoked" '' "$(cat "$W/stub.log" 2>/dev/null)"

echo "2 run-canary.sh with BRIDGE, server never answers: restores via switch-lane on exit"
PATH="$W/bin:$PATH" SWITCH_LANE="$W/switch-lane.sh" BRIDGE=http://stub:8100 HOME="$W/home" bash "$HERE/run-canary.sh" >"$W/out2" 2>&1; RC=$?
check_nonzero "exit not 0" "$RC"
check "switch-lane.sh invoked with qwen38-exl3" 'qwen38-exl3' "$(grep -o 'qwen38-exl3' "$W/stub.log" | head -1)"

echo "3 validate-run.sh without BRIDGE: fails fast"
PATH="$W/bin:$PATH" SWITCH_LANE="$W/switch-lane.sh" bash "$HERE/validate-run.sh" >"$W/out3" 2>&1; RC=$?
check_nonzero "exit not 0" "$RC"
check "failure message mentions BRIDGE" 'BRIDGE' "$(grep -o 'BRIDGE' "$W/out3" | head -1)"

echo "4 run-sweep.sh without BRIDGE: fails fast"
PATH="$W/bin:$PATH" SWITCH_LANE="$W/switch-lane.sh" bash "$HERE/run-sweep.sh" >"$W/out4" 2>&1; RC=$?
check_nonzero "exit not 0" "$RC"
check "failure message mentions BRIDGE" 'BRIDGE' "$(grep -o 'BRIDGE' "$W/out4" | head -1)"

echo
if [ "$fails" -eq 0 ]; then echo "all restore-trap tests passed"; else echo "$fails check(s) FAILED"; exit 1; fi
