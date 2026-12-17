#!/bin/bash
# Promote the pi-adapted Qwen3.8 EXL3 5.5bpw checkpoint to production on the existing
# qwen38-exl3.service, or roll back to ThinkingCap. The repo launcher is the source of truth. Its
# default arm is ThinkingCap: production was rolled back on 2026-11-20.
#   bash promote.sh          -> check everything first, back up the runtime launcher, install the
#                               repo launcher with the default arm changed to the pi-adapted arm,
#                               restart, verify the pi-adapted name is served and thinking is off
#                               by default
#   bash promote.sh rollback -> restore the backup (the ThinkingCap launcher), restart, verify
# If the restart or the verification fails, the script puts the previous launcher back and
# restarts the service again. Tests: bash test-promote.sh (stubs, no GPU).
set -euo pipefail
ROOT=${PROMOTE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}
SRC=$ROOT/configs/msi/serve-qwen38-exl3.sh
ARM=$ROOT/configs/msi/qwen38-exl3-canary/pi-55-mtp-262k-vision.env
# The runtime launcher. It must be the file that the unit runs (configs/msi/qwen38-exl3.service).
if [ -z "${PROMOTE_LAUNCHER:-}" ]; then
  # shellcheck disable=SC1091
  source "$ROOT/configs/msi/win-deploy.sh"
  PROMOTE_LAUNCHER="$WIN_DEPLOY/scripts/serve-qwen38-exl3.sh"
fi
L=$PROMOTE_LAUNCHER
B=$L.bak-pre-pi-adapted
KIT=${QWEN38_EXL3_KIT:?set QWEN38_EXL3_KIT to the deployment-kit checkout}
BRIDGE=${PROMOTE_BRIDGE:?set PROMOTE_BRIDGE to the bridge base URL of this box (e.g. http://<host>:8100)}
UNIT=qwen38-exl3.service
PI_NAME=qwen3.8-27b-pi-adapted-exl3-5.5bpw
TC_NAME=thinkingcap-qwen3.8-27b-exl3-5.5bpw
# The ThinkingCap launcher is one known file: configs/msi/serve-qwen38-exl3.sh at $TC_REV (main
# before PR #147), with LF line endings. A cut or changed copy does not have this checksum.
# The hash is over the file with the ARM_ENV line normalized to the bare form, so an installed
# launcher (which carries a baked arm default) hashes equal to the historical reference.
TC_REV=4f325aa
TC_SHA256=${PROMOTE_TC_SHA256:-041b55c6d2415e681ee04627b1e2a9baf4c5912168aba1780ea8eb10d35247ad}
MODE=${1:-promote}
GEN=; trap 'rm -f "$GEN"' EXIT

is_tc_launcher() { # the launcher is "ThinkingCap" if, with the managed ARM_ENV line
  # stripped, it hashes like the historical reference file or the current repo launcher.
  local tmp
  tmp=$(mktemp)
  sed 's|^ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-[^}]*}$|ARM_ENV=${QWEN38_EXL3_ARM_ENV:-}|' "$1" > "$tmp"
  if [ "$(sha256sum < "$tmp" | cut -d' ' -f1)" = "$TC_SHA256" ]; then
    rm -f "$tmp"; return 0
  fi
  if [ -f "$SRC" ]; then
    local src_h
    src_h=$(sed 's|^ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-[^}]*}$|ARM_ENV=${QWEN38_EXL3_ARM_ENV:-}|' "$SRC" | sha256sum | cut -d' ' -f1)
    if [ "$(sha256sum < "$tmp" | cut -d' ' -f1)" = "$src_h" ]; then
      rm -f "$tmp"; return 0
    fi
  fi
  rm -f "$tmp"; return 1
}
tc_hint() { echo "  get it from git: git -C $ROOT show $TC_REV:configs/msi/serve-qwen38-exl3.sh | sed 's/\\r\$//' > $B"; }

# ---- checks before any file changes ----
# Supported unit form: ExecStart=/bin/bash <launcher>, with the launcher as the script operand.
unit_exec=$(systemctl --user show -p ExecStart "$UNIT") || { echo "cannot read ExecStart of $UNIT"; exit 1; }
case "$unit_exec" in
  *"argv[]=/bin/bash $L ;"*) ;;
  *) echo "REFUSING: $UNIT does not run '/bin/bash $L'"; echo "  $unit_exec"; exit 1 ;;
esac
# The deployed launcher copy cannot resolve the arm from its own directory; the launcher is
# baked with the arm as its default (see bake-arm.sh). A manager-set QWEN38_EXL3_ARM_ENV
# (a temporary arm override) still wins. The known arms are the canary defaults; refuse
# anything else rather than silently overriding it.
env_out=$(systemctl --user show-environment) || { echo "cannot read the user manager environment"; exit 1; }
cur=$(printf '%s\n' "$env_out" | sed -n 's/^QWEN38_EXL3_ARM_ENV=//p' | head -1)
TC_ARM="$ROOT/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env"
BASE_ARM="$ROOT/configs/msi/qwen38-exl3-canary/55-mtp-262k-vision.env"
if [ -n "$cur" ] && [ "$cur" != "$ARM" ] && [ "$cur" != "$TC_ARM" ] && [ "$cur" != "$BASE_ARM" ]; then
  echo "REFUSING: QWEN38_EXL3_ARM_ENV is set to $cur (a temporary arm override)."
  echo "  remove it first or switch the arm deliberately: systemctl --user unset-environment QWEN38_EXL3_ARM_ENV"; exit 1
fi
orig_arm_env=$cur
[ -f "$L" ] || { echo "no runtime launcher at $L"; exit 1; }

if [ "$MODE" = rollback ]; then
  [ -f "$B" ] || { echo "no backup at $B"; tc_hint; exit 1; }
  is_tc_launcher "$B" || { echo "REFUSING: $B is not the ThinkingCap launcher (checksum)"; tc_hint; exit 1; }
  NEW=$B; NEW_DESC=$B; WANT=$TC_NAME
else
  for f in "$SRC" "$ARM"; do [ -f "$f" ] || { echo "missing $f"; exit 1; }; done
  for f in "$SRC" "$ARM"; do
    if grep -q $'\r' "$f"; then echo "$f contains CR line endings; run: sed -i 's/\\r\$//' $f"; exit 1; fi
  done
  bash -n "$SRC"
  MODEL_DIR=$(. "$ARM"; echo "$MODEL_DIR")
  VENV_DIR=$(. "$ARM"; echo "$VENV_DIR")
  [ -f "$MODEL_DIR/config.json" ] || { echo "no checkpoint at $MODEL_DIR (see README.md, 'Build the checkpoint')"; exit 1; }
  # The launcher makes the same check at startup. A failure there is a restart loop, so check here.
  "$VENV_DIR/bin/python" "$KIT/tools/serve_openai.py" --help 2>&1 | grep -q -- '--default_thinking' \
    || { echo "the kit server has no --default_thinking; run: python3 $ROOT/configs/msi/pi-adapted-exl3/kit-default-thinking.py $KIT/tools/serve_openai.py"; exit 1; }
  # Keep the first backup: a second promote must not replace it with a pi-adapted launcher.
  if [ -e "$B" ]; then
    is_tc_launcher "$B" || { echo "REFUSING: backup $B is not the ThinkingCap launcher (checksum); fix it first"; tc_hint; exit 1; }
  else
    is_tc_launcher "$L" || { echo "REFUSING: no backup, and $L is not the ThinkingCap launcher (checksum)"; tc_hint; exit 1; }
    cp "$L" "$B.tmp.$$"; mv -f "$B.tmp.$$" "$B"   # a partial copy never gets the backup name
  fi
  # The repo launcher has the ThinkingCap arm as its default (production since the rollback of
  # 2026-11-20). The pi-adapted launcher is the same file with the default arm changed.
  GEN=$(mktemp)
  sed 's#^SCRIPT_DIR_CANDIDATE="\(.*\)/tc38-55-mtp-262k-vision\.env"$#SCRIPT_DIR_CANDIDATE="\1/pi-55-mtp-262k-vision.env"#' "$SRC" > "$GEN"
  [ "$(grep -c '^SCRIPT_DIR_CANDIDATE=".*/pi-55-mtp-262k-vision\.env"$' "$GEN")" = 1 ] \
    || { echo "REFUSING: $SRC has no default-arm line for tc38-55-mtp-262k-vision.env to change"; exit 1; }
  NEW=$GEN; NEW_DESC="$SRC with the default arm pi-55-mtp-262k-vision"; WANT=$PI_NAME
fi

# ---- install ----
PREV=$L.prev.$$; RESP=$(mktemp)
cp -p "$L" "$PREV"
cp "$NEW" "$L.new.$$"; chmod +x "$L.new.$$"
# Bake the arm into the installed launcher (defaults persist across restarts; a manager-set
# QWEN38_EXL3_ARM_ENV still wins). The backup file is never modified.
if [ "$MODE" = rollback ]; then
  ARM_TO_BAKE="$TC_ARM"
else
  ARM_TO_BAKE="$ARM"
fi
bash "$ROOT/configs/msi/bake-arm.sh" "$L.new.$$" "$ARM_TO_BAKE"
mv -f "$L.new.$$" "$L"
echo "installed $NEW_DESC -> $L (backup: $B)"
# The launcher carries the arm as its default; drop any stale manager override so the new
# default takes effect. A deliberate override set by the operator after the install is honored.
systemctl --user unset-environment QWEN38_EXL3_ARM_ENV 2>/dev/null || true

served() {  # is $WANT one of the model ids in /v1/models? (exact match)
  curl -s -m 5 "$BRIDGE/v1/models" | WANT=$WANT python3 -c '
import json, os, sys
try:
    ids = [m.get("id") for m in json.load(sys.stdin)["data"]]
except Exception:
    sys.exit(1)
sys.exit(0 if os.environ["WANT"] in ids else 1)'
}

verify() {
  local i code ok=0
  for i in $(seq 1 "${PROMOTE_WAIT_TRIES:-60}"); do
    sleep 5
    if served; then ok=1; break; fi
  done
  [ "$ok" = 1 ] || { echo "FAIL: $WANT is not served"; return 1; }
  curl -s -m 5 "$BRIDGE/health"; echo
  # A request that does not mention thinking: the pi-adapted lane must answer without reasoning.
  code=$(curl -s -m 300 -o "$RESP" -w '%{http_code}' "$BRIDGE/v1/chat/completions" -H 'content-type: application/json' \
    -d "{\"model\":\"$WANT\",\"messages\":[{\"role\":\"user\",\"content\":\"What is 17*23? Reply with the number only.\"}],\"max_tokens\":2000}") || code=000
  [ "$code" = 200 ] || { echo "FAIL: chat on $WANT: HTTP $code: $(head -c 300 "$RESP")"; return 1; }
  MODE=$MODE python3 - "$RESP" <<'PY' || return 1
import json, os, sys
try:
    c = json.load(open(sys.argv[1]))["choices"][0]
    m = c["message"]
    content = (m.get("content") or "").strip()
    reasoning = m.get("reasoning_content") or m.get("reasoning") or ""
except Exception as e:
    sys.exit(f"FAIL: chat response is not a completion: {e}")
if c.get("finish_reason") != "stop":
    sys.exit(f"FAIL: finish_reason is {c.get('finish_reason')!r}, not 'stop'")
if content not in ("391", "391."):
    sys.exit(f"FAIL: the answer is {content[:80]!r}, not 391")
if os.environ["MODE"] != "rollback" and reasoning:
    sys.exit(f"FAIL: thinking is not off by default ({len(reasoning)} reasoning chars)")
print(f"chat OK (reasoning chars: {len(reasoning)})")
PY
}

# From here the runtime launcher is the new one. Each failure, also of systemctl, goes to the restore.
if systemctl --user restart "$UNIT" && verify; then
  rm -f "$PREV" "$RESP"
  echo "$MODE verified"
else
  echo "$MODE FAILED; restoring the previous launcher"
  mv -f "$PREV" "$L"; rm -f "$RESP"
  # No manager override is set by this script; restore any override that existed on entry.
  if [ -n "$orig_arm_env" ]; then
    systemctl --user set-environment QWEN38_EXL3_ARM_ENV="$orig_arm_env"
  else
    systemctl --user unset-environment QWEN38_EXL3_ARM_ENV 2>/dev/null || true
  fi
  if systemctl --user restart "$UNIT"; then
    echo "previous launcher restored and $UNIT restarted; check: curl -s $BRIDGE/v1/models"
  else
    echo "previous launcher restored, but the restart FAILED; run: systemctl --user restart $UNIT"
  fi
  exit 1
fi
