#!/bin/bash
# Tests for promote.sh. No GPU, no systemd, no network: systemctl, curl and sleep are stubs.
#   bash configs/msi/pi-adapted-exl3/test-promote.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PROMOTE=$HERE/promote.sh
PI_NAME=qwen3.8-27b-pi-adapted-exl3-5.5bpw
TC_NAME=thinkingcap-qwen3.8-27b-exl3-5.5bpw
fails=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }

setup() {
  W=$(mktemp -d)
  TC_REV=4f325aa
  mkdir -p "$W/root/configs/msi/qwen38-exl3-canary" "$W/run" "$W/bin" "$W/kit/tools" "$W/venv/bin" "$W/model"
  cp "$HERE/../bake-arm.sh" "$W/root/configs/msi/bake-arm.sh"
  SRC=$W/root/configs/msi/serve-qwen38-exl3.sh
  L=$W/run/serve-qwen38-exl3.sh
  B=$L.bak-pre-pi-adapted
  # The repo launcher has the ThinkingCap arm as its default. promote.sh installs it with the
  # default arm changed to the pi-adapted arm ($W/pi-launcher). Comment lines do not change.
  printf '#!/bin/bash\n_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\nSCRIPT_DIR_CANDIDATE="$_SCRIPT_DIR/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env"\nARM_ENV=${QWEN38_EXL3_ARM_ENV:-}\n# repo launcher; other arm: $_SCRIPT_DIR/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env\n' > "$SRC"
  ARM_FILE=$W/root/configs/msi/qwen38-exl3-canary/pi-55-mtp-262k-vision.env
  TC_ARM_FILE=$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env
  cat > "$W/pi-launcher" <<EOF
#!/bin/bash
_SCRIPT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_DIR_CANDIDATE="\$_SCRIPT_DIR/qwen38-exl3-canary/pi-55-mtp-262k-vision.env"
ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-$ARM_FILE}
# repo launcher; other arm: \$_SCRIPT_DIR/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env
EOF
  # Create arm fixture files before the launcher is installed.
  printf 'MODEL_DIR=%s\nVENV_DIR=%s\n' "$W/model" "$W/venv" > "$TC_ARM_FILE"
  printf 'MODEL_DIR=%s\nVENV_DIR=%s\n' "$W/model" "$W/venv" > "$ARM_FILE"
  echo '{}' > "$W/model/config.json"
  # The installed launcher is the real reference launcher (TC_REV) with the arm
  # default baked to the canary env file - the deployed shape after a promote.
  REPO=$(git -C "$HERE/../../.." rev-parse --show-toplevel 2>/dev/null || true)
  if [ -n "$REPO" ] && git -C "$REPO" show "$TC_REV:configs/msi/serve-qwen38-exl3.sh" > "$W/ref.sh" 2>/dev/null; then
    sed 's/\r$//' "$W/ref.sh" > "$L"
    bash "$W/root/configs/msi/bake-arm.sh" "$L" "$TC_ARM_FILE"
    rm -f "$W/ref.sh"
  else
    sed 's|^ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-}$|ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-'"$TC_ARM_FILE"'}|' "$SRC" > "$L"
  fi
  cp "$L" "$W/tc-launcher"
  : > "$W/kit/tools/serve_openai.py"
  printf '#!/bin/bash\necho "usage: --vision ${STUB_KIT_FLAGS-} "\n' > "$W/venv/bin/python"
  # systemctl stub. STUB_FAIL = a pattern; the first call that matches it returns 1.
  cat > "$W/bin/systemctl" <<'EOF'
#!/bin/bash
echo "$*" >> "$STUB_LOG"
if [ -n "${STUB_FAIL:-}" ] && [ ! -e "$STUB_LOG.failed" ]; then
  case "$*" in *"$STUB_FAIL"*) : > "$STUB_LOG.failed"; exit 1 ;; esac
fi
case "$*" in
  *"show -p ExecStart"*) echo "ExecStart={ path=/bin/bash ; argv[]=$STUB_UNIT_ARGV ; ignore_errors=no ; }" ;;
  *show-environment*) [ -z "${STUB_ENV:-}" ] || echo "$STUB_ENV" ;;
esac
exit 0
EOF
  cat > "$W/bin/curl" <<'EOF'
#!/bin/bash
out=; url=
while [ $# -gt 0 ]; do
  case "$1" in -o) out=$2; shift ;; -m|-H|-d|-w) shift ;; http*) url=$1 ;; esac
  shift
done
case "$url" in
  */v1/models) printf '{"data":[{"id":"%s"}]}' "$STUB_SERVED" ;;
  */health) printf '{"status":"ok"}' ;;
  */v1/chat/completions)
    if [ -n "$out" ]; then printf '%s' "$STUB_CHAT" > "$out"; printf '%s' "${STUB_CODE:-200}"; else printf '%s' "$STUB_CHAT"; fi ;;
esac
EOF
  printf '#!/bin/bash\nexit 0\n' > "$W/bin/sleep"
  chmod +x "$W/bin/"* "$W/venv/bin/python"
  export STUB_LOG=$W/systemctl.log STUB_UNIT_ARGV="/bin/bash $L" STUB_SERVED=$PI_NAME STUB_CODE=200
  export STUB_KIT_FLAGS=--default_thinking STUB_FAIL= STUB_ENV=
  export STUB_CHAT='{"id":"chatcmpl-1","choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"391"}}]}'
  : # TC checksum: the promote script's own default (the real TC_REV reference)
  : > "$STUB_LOG"
}
run() {  # run promote.sh with the stubs; sets RC and OUT
  OUT=$(PATH="$W/bin:$PATH" PROMOTE_ROOT="$W/root" PROMOTE_LAUNCHER="$L" PROMOTE_BRIDGE=http://stub \
        PROMOTE_WAIT_TRIES=2 QWEN38_EXL3_KIT="$W/kit" bash "$PROMOTE" "$@" 2>&1); RC=$?
}
restarts() { grep -c "restart qwen38-exl3.service" "$STUB_LOG"; }
chat() { STUB_CHAT='{"id":"c","choices":[{"finish_reason":"'"$1"'","message":{"role":"assistant","content":"'"$2"'"'"${3:-}"'}}]}'; }

echo "1 promote, all checks pass"
setup; run
check "exit 0" '[ $RC -eq 0 ]'
check "launcher is the repo launcher with the pi-adapted default arm" 'cmp -s "$L" "$W/pi-launcher"'
check "backup is the ThinkingCap launcher" 'cmp -s "$B" "$W/tc-launcher"'
check "no temporary files left" '[ "$(ls "$W/run" | wc -l)" -eq 2 ]'

echo "2 the unit runs a different launcher"
setup; STUB_UNIT_ARGV="/bin/bash /x/other/serve-qwen38-exl3.sh"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "3 wrong answer, but 391 is in the response id"
setup; STUB_CHAT='{"id":"chatcmpl-391","choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"400"}}]}'; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'
check "restarted again after the restore" '[ "$(restarts)" -eq 2 ]'

echo "4 the new name is never served (startup failure)"
setup; STUB_SERVED=$TC_NAME; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'
check "restarted again after the restore" '[ "$(restarts)" -eq 2 ]'

echo "5 answer cut by the token limit"
setup; chat length 391; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'

echo "6 HTTP error with 391 in the body"
setup; STUB_CODE=500; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'

echo "7 thinking is not off by default"
setup; chat stop 391 ',"reasoning_content":"17*23"'; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'

echo "8 a partial backup file exists"
setup; printf '#!/bin/bash\nARM_E' > "$B"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "9 no backup, and the runtime launcher is not the ThinkingCap launcher"
setup; cp "$SRC" "$L"; echo "bogus extra line" >> "$L"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "no backup written" '[ ! -e "$B" ]'

echo "10 the kit does not know --default_thinking"
setup; STUB_KIT_FLAGS=; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "11 rollback"
setup
run; STUB_SERVED=$TC_NAME; : > "$STUB_LOG"; run rollback
check "exit 0" '[ $RC -eq 0 ]'
check "launcher is the ThinkingCap launcher" 'cmp -s "$L" "$W/tc-launcher"'

echo "12 rollback fails its check"
setup; run; : > "$STUB_LOG"; run rollback
check "exit not 0" '[ $RC -ne 0 ]'
check "pi-adapted launcher restored" 'cmp -s "$L" "$W/pi-launcher"'

echo "13 the restart command returns an error"
setup; STUB_FAIL="restart qwen38-exl3.service"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'
check "restarted again after the restore" '[ "$(restarts)" -eq 2 ]'

echo "14 an arm override is set in the user manager"
setup; STUB_ENV="QWEN38_EXL3_ARM_ENV=\$'/x/some arm.env'"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "15 the user manager environment cannot be read"
setup; STUB_FAIL="show-environment"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "16 the backup is cut after the ARM_ENV line (valid syntax)"
setup; head -n 2 "$W/tc-launcher" > "$B"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "17 the unit runs another script and has the launcher as an argument"
setup; STUB_UNIT_ARGV="/bin/bash /tmp/other-launcher $L"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "18 the answer is -391"
setup; chat stop -391; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'

echo "19 a served id that the name matches only as a regular expression"
setup; STUB_SERVED=qwen3x8-27b-pi-adapted-exl3-5x5bpw; run
check "exit not 0" '[ $RC -ne 0 ]'
check "previous launcher restored" 'cmp -s "$L" "$W/tc-launcher"'

echo "20 the answer has a final period"
setup; chat stop 391.; run
check "exit 0" '[ $RC -eq 0 ]'

echo "21 the repo launcher does not have the ThinkingCap arm as its default"
setup; python3 -c "import sys; p=sys.argv[1]; t=open(p).read(); open(p,'w').write(t.replace('/tc38-55-mtp-262k-vision.env\"','/55-mtp-262k-vision.env\"'))" "$SRC"; run
check "exit not 0" '[ $RC -ne 0 ]'
check "launcher not changed" 'cmp -s "$L" "$W/tc-launcher"'
check "no restart" '[ "$(restarts)" -eq 0 ]'

echo "22 rollback with a real raw reference backup (no PROMOTE_TC_SHA256 override)"
setup
RAW=$W/raw-launcher.sh
REPO=$(git -C "$HERE/../../.." rev-parse --show-toplevel)
git -C "$REPO" show "$TC_REV:configs/msi/serve-qwen38-exl3.sh" | sed 's/\r$//' > "$RAW"
cp "$RAW" "$L"
cp "$RAW" "$B"
STUB_SERVED=$TC_NAME
run rollback
[ $RC -ne 0 ] && echo "22 OUT: $OUT"
check "exit 0" '[ $RC -eq 0 ]'
check "the pristine file's arm is baked but the rest is unchanged" 'cmp -s <(grep -v ARM_ENV= "$RAW") <(grep -v ARM_ENV= "$L")'

echo "23 rollback with a pristine repo launcher whose arm was never baked"
setup
cp "$SRC" "$L"
cp "$SRC" "$B"
STUB_SERVED=$TC_NAME
run rollback
[ $RC -ne 0 ] && echo "23 OUT: $OUT"
check "exit 0" '[ $RC -eq 0 ]'
check "launcher is the repo fixture with the arm baked" 'diff <(grep -v ARM_ENV= "$L") <(grep -v ARM_ENV= "$SRC") > /dev/null && grep -qF "ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-$TC_ARM_FILE}" "$L"'

echo
if [ "$fails" -eq 0 ]; then echo "all promote.sh tests passed"; else echo "$fails check(s) FAILED"; exit 1; fi
