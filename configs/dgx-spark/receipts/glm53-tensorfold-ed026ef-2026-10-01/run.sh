#!/bin/bash
# usage: run.sh [PORT] [UPSTREAM]   e.g. run.sh 8888 http://10.10.0.2:8888
set -e
PORT=${1:-8888}; UPSTREAM=${2:-http://10.10.0.2:8888}; NAME=${NAME:-glm-proxy}
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --restart unless-stopped --network host \
  -e PORT="$PORT" -e UPSTREAM="$UPSTREAM" glm-proxy:latest >/dev/null
echo "$NAME: :$PORT -> $UPSTREAM"
