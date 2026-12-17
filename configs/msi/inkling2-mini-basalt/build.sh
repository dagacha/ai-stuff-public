#!/bin/bash
# Basalt (jesdga95/basalt, main) for Inkling 2 Mini: clone, build the inkling2 engine only, download the pack.
# Does not touch the GPU or production.
#   systemd-run --user --unit basalt-build --collect bash -c 'bash "$PWD/configs/msi/inkling2-mini-basalt/build.sh" > ~/basalt-build.log 2>&1'
set -uo pipefail
export PATH="$HOME/.local/bin:/usr/local/cuda-13/bin:$PATH"
B=${BASALT_HOME:-$HOME/basalt}
[ -d $B/.git ] || git clone https://github.com/jesdga95/basalt $B || exit 1
cd $B || exit 1
git fetch -q origin main && git checkout -q ${BASALT_REF:-origin/main} || exit 1
echo "COMMIT $(git rev-parse HEAD) $(git log -1 --format=%cI)"
mkdir -p models
( hf download jesdga/Inkling-2-Mini-Basalt Inkling-2-Mini-NVFP4-DQ8.basalt --local-dir models > "$HOME/basalt-dl.log" 2>&1
  echo "f7b4e5f8e17681c4735a7dfc51ffd8e805c44184fad4e1778b13187d79dc3787  models/Inkling-2-Mini-NVFP4-DQ8.basalt" | sha256sum -c >> "$HOME/basalt-dl.log" 2>&1
  echo "DL_RC=$?" >> "$HOME/basalt-dl.log" ) &
python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt; echo "PIP_RC=$?"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=inkling2 -DCMAKE_CUDA_COMPILER=/usr/local/cuda-13/bin/nvcc; echo "CONFIGURE_RC=$?"
nice -n 10 cmake --build build -j 12; echo "BUILD_RC=$?"
ls -la bin/
wait
tail -3 "$HOME/basalt-dl.log"
echo BUILD_DONE
