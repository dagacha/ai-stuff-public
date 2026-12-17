#!/bin/bash
# Rewrite the ARM_ENV line of an installed serve-qwen38-exl3.sh so that the
# launcher's DEFAULT arm resolves to the given canary arm file - persistently,
# across reboots and user-manager restarts (a manager-set override still wins).
# Handles bare lines (ARM_ENV=${QWEN38_EXL3_ARM_ENV:-}) and non-empty legacy
# defaults (ARM_ENV=${QWEN38_EXL3_ARM_ENV:-/old/path/arm.env}) alike.
# The canary promote and the thinkingcap/pi-adapted promote scripts call this
# on every launcher they install, so the deployed launcher needs no environment
# variable at service start time.
#   bash configs/msi/bake-arm.sh <launcher> <arm-env-file>
# Paths must not contain '&', '|' or '\' (the arm path is inserted into a sed
# replacement).
set -euo pipefail

L=${1:?usage: bake-arm.sh <launcher> <arm-env-file>}
ARM=${2:?usage: bake-arm.sh <launcher> <arm-env-file>}
[ -f "$L" ] || { echo "missing launcher: $L" >&2; exit 1; }
[ -f "$ARM" ] || { echo "missing arm env file: $ARM" >&2; exit 1; }

if grep -qF "ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-$ARM}" "$L"; then
  exit 0   # already baked
fi
sed "s|^ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-[^}]*}\$|ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-$ARM}|" "$L" > "$L.tmp.$$"
if [ "$(grep -cF "ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-$ARM}" "$L.tmp.$$")" != 1 ]; then
  echo "REFUSING: $L has no ARM_ENV line to bake with" >&2
  rm -f "$L.tmp.$$"
  exit 1
fi
# preserve the launcher's mode (the replacement is a plain file without the
# executable bit). GNU stat first: on GNU coreutils, 'stat -f' means filesystem
# status, and succeeds with wrong output while making the fallback unreachable.
MODE=$(stat -c '%a' "$L" 2>/dev/null || stat -f '%Lp' "$L")
chmod "$MODE" "$L.tmp.$$"
mv -f "$L.tmp.$$" "$L"
