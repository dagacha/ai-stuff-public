#!/bin/bash
# Node + pinned pi bundle inside WSL for VulcanBench's pi harness (no sudo; everything under ~/opt).
#   ~/opt/node            official Node 24 linux-x64 tarball
#   ~/opt/pi              npm install of @earendil-works/pi-coding-agent@$PI_VER (--ignore-scripts)
#   ~/opt/pi-config       models.json for the local llama.cpp test server (provider "local")
set -euo pipefail
PI_VER=${PI_VER:-1.5.2}
LANIP=$(hostname -I | awk '{for(i=1;i<=NF;i++) if ($i ~ /^192\.168\./) {print $i; exit}}')
mkdir -p ~/opt && cd ~/opt
if [ ! -x ~/opt/node/bin/node ]; then
  F=$(curl -fsS https://nodejs.org/dist/latest-v24.x/SHASUMS256.txt | grep -o 'node-v[0-9.]*-linux-x64.tar.xz' | head -1)
  curl -fsSLO "https://nodejs.org/dist/latest-v24.x/$F"
  curl -fsS https://nodejs.org/dist/latest-v24.x/SHASUMS256.txt | grep " $F\$" | sha256sum -c -
  rm -rf node && mkdir node && tar -xJf "$F" -C node --strip-components=1 && rm "$F"
fi
export PATH=$HOME/opt/node/bin:$PATH
node --version
mkdir -p ~/opt/pi && cd ~/opt/pi
npm install --prefix ~/opt/pi --ignore-scripts --no-audit --no-fund "@earendil-works/pi-coding-agent@$PI_VER" 2>&1 | tail -3
CLI=~/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js
ls -la "$CLI"; sha256sum "$CLI"
PI_OFFLINE=1 node "$CLI" --version
mkdir -p ~/opt/pi-config
cat > ~/opt/pi-config/models.json <<EOF
{
  "providers": {
    "local": {
      "baseUrl": "http://$LANIP:8102/v1",
      "api": "openai-completions",
      "apiKey": "PI_LOCAL_API_KEY",
      "models": [
        { "id": "qwen3.8-pi-lora", "contextWindow": 131072, "maxTokens": 16384 },
        { "id": "qwen3.8-pi-base-xhigh", "contextWindow": 131072, "maxTokens": 16384, "reasoning": true },
        { "id": "qwen3.8-pi-base-nothink", "contextWindow": 131072, "maxTokens": 16384 }
      ]
    }
  }
}
EOF
cat ~/opt/pi-config/models.json
PI_OFFLINE=1 node "$CLI" --help 2>&1 | head -80
