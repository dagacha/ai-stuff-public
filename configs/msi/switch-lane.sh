#!/bin/bash
# Switch the active model lane on the MSI 5090. One lane holds the GPU at a
# time; the 8100 Tailscale bridge serves whichever is up, so clients don't
# change. Usage: switch-lane.sh thinkingcap|qwen38|qwen38-exl3|inkling-basalt|status
#   thinkingcap     vLLM ThinkingCap-Qwen3.6 (text-only)
#   qwen38          vLLM Qwen3.8 NVFP4 + TurboQuant KV (text-only, 91/67 teb)
#   qwen38-exl3     exllamav3 Qwen3.8 EXL3 5.5bpw + MTP + vision (production 2026-09-03 to 2026-11-23)
#   inkling-basalt  Basalt Inkling 2 Mini + vision (production since 2026-11-23)
# The other lanes are stopped before the target starts (systemctl stop returns when the unit is down),
# so the target does not start while another lane holds port 8101 or the GPU. The switch is done only
# when the target answers a completion through the bridge: /health can answer before the model is loaded.
# Tests: bash inkling2-mini-basalt/test-helpers.sh (stubs).
set -euo pipefail

LANES=(thinkingcap qwen38 qwen38-exl3 inkling-basalt)
declare -A UNIT=( [thinkingcap]=vllm.service [qwen38]=qwen38.service [qwen38-exl3]=qwen38-exl3.service
                  [inkling-basalt]=inkling-basalt.service )

case "${1:-status}" in
  status)
    for lane in "${LANES[@]}"; do
      printf "%-14s %s\n" "$lane" "$(systemctl --user is-active "${UNIT[$lane]}" 2>/dev/null || true)"
    done
    exit 0 ;;
  thinkingcap|qwen38|qwen38-exl3|inkling-basalt) target=$1 ;;
  *) echo "usage: $0 thinkingcap|qwen38|qwen38-exl3|inkling-basalt|status" >&2; exit 2 ;;
esac

# Fail before anything is stopped: a missing bridge URL is a configuration
# error, not a reason to stop production.
BRIDGE=${BRIDGE:?set BRIDGE to the bridge base URL of this box (e.g. http://<host>:8100)}

answers() {  # the lane behind the bridge gives a completion for the model it lists
  local id
  id=$(curl -fsS -m 5 "$BRIDGE/v1/models" | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"][0]["id"])') || return 1
  curl -fsS -m 300 "$BRIDGE/v1/chat/completions" -H 'content-type: application/json' \
    -d "{\"model\":\"$id\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with the single word OK.\"}],\"max_tokens\":64}" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin); sys.exit(0 if r["choices"] and r["usage"]["completion_tokens"] > 0 else 1)' || return 1
  echo "model: $id"
}

for lane in "${LANES[@]}"; do
  [ "$lane" = "$target" ] || systemctl --user stop "${UNIT[$lane]}" 2>/dev/null || true
done
sleep 5
systemctl --user start "${UNIT[$target]}"

echo "waiting for $target on the 8100 bridge..."
for i in $(seq 1 60); do
  if curl -s -m 3 -o /dev/null -w "%{http_code}" "$BRIDGE/health" | grep -q 200 && answers; then
    echo "$target is up (a completion through the bridge passed)"; exit 0
  fi
  sleep 10
done
echo "TIMEOUT: $target did not answer a completion through the bridge in 10 min" >&2
exit 1
