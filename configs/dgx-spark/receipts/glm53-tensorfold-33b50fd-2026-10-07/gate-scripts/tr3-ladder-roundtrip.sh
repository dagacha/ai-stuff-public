#!/bin/bash
# 2026-10-05: prefill ladder on TR3 with the v1.5 engine, then back to the approved serving (stock v1.5 checkpoint).
R=~/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold; cd $R
idle() { for i in $(seq 1 60); do n=$(curl -s -m 5 localhost:8888/health | python3 -c 'import json,sys; print(json.load(sys.stdin)["requests_running"])' 2>/dev/null); [ "$n" = 0 ] && return 0; sleep 10; done; return 1; }
echo "== $(date) waiting for TR3 copy"
while [ ! -f ~/tf-logs/prepare-tr3-back.exit ]; do sleep 15; done
echo "prepare exit $(cat ~/tf-logs/prepare-tr3-back.exit)"
if [ "$(cat ~/tf-logs/prepare-tr3-back.exit)" = 0 ]; then
  idle || echo "WARN: server still busy after 10 min, restarting anyway"
  echo "== $(date) restart on TR3"
  if ./start.sh restart > ~/tf-logs/start-tr3-back.log 2>&1; then
    docker inspect glm53-flash-tf --format '{{json .Config.Cmd}}' | grep -o 'models--[^/]*' | head -1
    echo "== $(date) ladder tr3-v1.5"
    python3 ~/runs/prefill-ladder.py tr3-v1.5 > ~/runs/prefill-ladder-tr3-v1.5.txt 2>&1; echo "ladder exit $?"
  else echo "TR3 START FAILED (see ~/tf-logs/start-tr3-back.log)"; fi
fi
echo "== $(date) restore stock config and restart"
cp ~/tf-logs/local.sh.v1.5-stock.bak scripts/local.sh
idle || true
./start.sh restart > ~/tf-logs/start-stock-back.log 2>&1; echo "stock start exit $?"
docker inspect glm53-flash-tf --format '{{json .Config.Cmd}}' | grep -o 'models--[^/]*' | head -1
echo "== $(date) ROUNDTRIP DONE"
