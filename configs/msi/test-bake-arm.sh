#!/bin/bash
# Bake-arm test: an installed launcher with a baked default arm starts without a
# runtime-only set-environment variable. Stubs only: no systemd, no GPU, no kit.
#   bash configs/msi/test-bake-arm.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
fails=0
check() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1 (got: $3)"; fails=$((fails + 1)); fi; }

W=$(mktemp -d)
mkdir -p "$W/root/configs/msi/qwen38-exl3-canary" "$W/run"
# the canary arm file (fixture), no real checkpoint
printf 'MODEL_DIR=%s\nVENV_DIR=%s\n' "$W/model" "$W/venv" > "$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env"
sed -e 's/\$WIN_DEPLOY/x/' "$HERE/serve-qwen38-exl3.sh" > "$W/run/serve-qwen38-exl3.sh"
chmod +x "$W/run/serve-qwen38-exl3.sh"

echo "1 bake-arm.sh rewrites the ARM_ENV line to the baked default"
bash "$HERE/bake-arm.sh" "$W/run/serve-qwen38-exl3.sh" "$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env"
check "launcher contains the baked default" 'y' "$(grep -qF "ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env}" "$W/run/serve-qwen38-exl3.sh" && echo y || echo n)"

echo "2 a launcher with a baked default passes the arm check with no manager variable"
env -i PATH="$PATH" QWEN38_EXL3_KIT="$W" bash "$W/run/serve-qwen38-exl3.sh" >"$W/out" 2>&1; RC=$?
check "does not fail on the arm (no QWEN38_EXL3_ARM_ENV error message)" 'n' "$(grep -q 'set QWEN38_EXL3_ARM_ENV' "$W/out" && echo y || echo n)"
check "launcher proceeds to later startup checks (error text is not about the arm)" 'y' "$(grep -q 'error:' "$W/out" && echo y || echo n)"

echo "3 idempotence: a baked launcher is not rewritten"
hash1=$(sha256sum < "$W/run/serve-qwen38-exl3.sh" | cut -d' ' -f1)
bash "$HERE/bake-arm.sh" "$W/run/serve-qwen38-exl3.sh" "$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env"
hash2=$(sha256sum < "$W/run/serve-qwen38-exl3.sh" | cut -d' ' -f1)
check "identical after the second call" "$hash1" "$hash2"

echo "3b baking an old-format launcher with a non-empty arm default"
OLD="$W/old-launcher.sh"
printf '#!/bin/bash\nARM_ENV=${QWEN38_EXL3_ARM_ENV:-/old/path/arm.env}\n# pristine old launcher\nexec server\n' > "$OLD"
chmod 755 "$OLD"
bash "$HERE/bake-arm.sh" "$OLD" "$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env"
check "non-empty default is baked" 'y' "$(grep -qF "ARM_ENV=\${QWEN38_EXL3_ARM_ENV:-$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env}" "$OLD" && echo y || echo n)"
# GNU stat -c '%a' first: GNU coreutils treats 'stat -f' as filesystem status and
# returns wrong output, leaving the BSD fallback unreachable.
check "executable bit preserved" '755' "$(stat -c '%a' "$OLD" 2>/dev/null || stat -f '%Lp' "$OLD")"

echo "4 bake-arm.sh refuses a launcher without the bare ARM_ENV line"
printf '#!/bin/bash\nexec server\n' > "$W/run/no-arm.sh"
bash "$HERE/bake-arm.sh" "$W/run/no-arm.sh" "$W/root/configs/msi/qwen38-exl3-canary/tc38-55-mtp-262k-vision.env" >"$W/out4" 2>&1; RC=$?
check "exit not 0" '1' "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"

echo
if [ "$fails" -eq 0 ]; then echo "all bake-arm tests passed"; else echo "$fails check(s) FAILED"; exit 1; fi
