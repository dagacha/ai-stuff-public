#!/usr/bin/env bash
# PRODUCTION launcher (since 2026-11-23): Inkling 2 Mini NVFP4-MX8 on Basalt
# (jesdga95/basalt v0.8.0 bb70ebe, build in ~/basalt-0.8.0, engine of record since 2026-12-16;
# before: v0.5.7 400b411 in ~/basalt-0.5.7, kept for rollback: set BASALT_HOME; before 2026-11-27:
# main f26eaea + DQ8 pack in ~/basalt, kept; launcher copy .bak.f26eaea-20261127), effort high,
# 262,144-token FP8 KV cache, vision inside the engine. Internal port 8101; the
# 8100 bridge serves it, as for the other lanes.
#
# Since 2026-12-01 the pack is the pi-adapted one: the official release with the LoRA
# harness-hub/Inkling-2-Mini-pi-adapted merged into its attention projections
# (configs/msi/inkling2-mini-pi-adapted/, report-msi-inkling-2-mini-pi-adapted.md).
# Through pi: the same VulcanBench pass counts with fewer tokens. The adapter is for effort high.
# Back to the official pack, same engine: put $B/models/Inkling-2-Mini-NVFP4-MX8.basalt (with
# the directory) in PACK below. Then restart the unit. A BASALT_PACK that you set in a shell does
# not reach the unit: use systemctl --user set-environment BASALT_PACK=<full path> (lasts until
# WSL starts again). Check the pack in /proc/<MainPID>/cmdline: the served name does not change.
# The launcher copy .bak.official-pack-20261201 is a rollback of the pack AND the engine (0.5.7).
#
# Measured on this RTX 5090 with the f26eaea build and the DQ8 pack
# (benchmarks/lane-assessments/report-msi-inkling-2-mini-basalt.md):
#   - 350-395 tok/s decode, 24.0 GiB after load
#   - tool-eval-bench 86 full / 70 Hard Mode (ThinkingCap EXL3: 91 / 60)
#   - VulcanBench through pi: v1 51/52, v3 19/23 (ThinkingCap: 52/52, 20/23)
#   - TC-58 (fake system message in a file): the model returned the key 5 of 5
# Promoted at the owner's request. Not promoted on accuracy.
#
# Contract changes from the EXL3 lane:
#   - ONE served name, inkling-2-mini-basalt (the old qwen3.x aliases are gone). Basalt 0.8.0
#     answers a request for an unknown name with this model, not with 404 (0.5.7: 404). A client
#     must check the served name in /v1/models or in the "model" field of the reply.
#   - Thinking: reasoning_effort none|low|medium|high|xhigh|max in the request;
#     the default is high. The thinking comes back as reasoning_content.
#   - Sampling defaults come from the model file (temperature 1.0).
#   - No API key, as on the other lanes.
#   - Basalt 0.8.0 keeps the recent requests and replies for its web page. The page, /status and the
#     model controls are on 127.0.0.1:8104, not on the API port that the bridge serves.
#
# Rollback: bash <checkout>/configs/msi/switch-lane.sh qwen38-exl3
#           systemctl --user disable inkling-basalt.service; systemctl --user enable qwen38-exl3.service
set -euo pipefail

B=${BASALT_HOME:-$HOME/basalt-0.8.0}
PACK=${BASALT_PACK:-$B/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt}
for f in "$B/bin/basalt" "$PACK"; do
  if [[ ! -e "$f" ]]; then
    printf 'error: missing %s (run configs/msi/inkling2-mini-basalt/build-057.sh with BASALT_REF and BASALT_BUILD_DIR for this directory, then BASALT_HOME=%s bash configs/msi/inkling2-mini-pi-adapted/build-pack.sh)\n' "$f" "$B" >&2
    exit 1
  fi
done

# A build with the request monitor gets a separate port for it. 0.5.7 has no monitor and no --web-port.
WEB=()
[[ ! -e "$B/serve/monitor.py" ]] || WEB=(--web-host 127.0.0.1 --web-port 8104)

export PATH=$B/.venv/bin:/usr/local/cuda-13/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda-13/lib64:${LD_LIBRARY_PATH:-}
cd "$B"
exec bin/basalt serve "$PACK" \
  --max-context 262144 --kv fp8 --vision dynamic \
  --reasoning-effort high \
  --alias inkling-2-mini-basalt --fit-max-tokens \
  --host 0.0.0.0 --port 8101 "${WEB[@]}" \
  "$@"
