#!/bin/bash
# Basalt v0.5.7 side build for Inkling 2 Mini, in ~/basalt-0.5.7 (the build in ~/basalt stays untouched as rollback).
# Clones at the tag, builds the inkling2 engine only, downloads the MX8 pack. Does not use the GPU.
# ~/basalt-0.5.7 was the PRODUCTION directory from 2026-11-27 and is the rollback since 2026-12-16 (production: ~/basalt-0.8.0). The script refuses to run when a server runs from
# the build directory: a build there changes what the next restart of the unit loads. For another version, set
# BASALT_BUILD_DIR to a new directory and BASALT_REF to the tag.
# Run from the checkout (the caller expands $PWD; a transient unit starts in the home directory):
#   systemd-run --user --unit basalt-build-057 --collect bash -c "bash '$PWD/configs/msi/inkling2-mini-basalt/build-057.sh' > ~/basalt-build-057.log 2>&1"
# Exit status 1 at the first failed step. BUILD_DONE is printed only when the binary and the pack are there, and the
# checksum passed if PACK_SHA256 is set. Tests: bash test-helpers.sh (stubs).
set -uo pipefail
export PATH="$PATH:$HOME/.local/bin:/usr/local/cuda-13/bin"
REF=${BASALT_REF:-v0.5.7}
B=${BASALT_BUILD_DIR:-$HOME/basalt-0.5.7}
DL=${DL_LOG:-$HOME/basalt-dl-057.log}
PACK=Inkling-2-Mini-NVFP4-MX8.basalt
die() { echo "BUILD FAILED: $1"; exit 1; }
if pgrep -f -- "--engine-bin $B/bin/basalt" >/dev/null; then die "a server serves from $B. Set BASALT_BUILD_DIR to a new directory."; fi
[ -d $B/.git ] || git clone -q https://github.com/jesdga95/basalt $B || die "clone"
cd $B || die "cd $B"
git fetch -q --tags origin && git checkout -q "$REF" || die "checkout $REF"
echo "COMMIT $(git rev-parse HEAD) $(git describe --tags) $(git log -1 --format=%cI)"
mkdir -p models
( hf download jesdga/Inkling-2-Mini-Basalt $PACK --local-dir models > $DL 2>&1 || { echo "HF FAILED" >> $DL; exit 1; }
  [ -z "${PACK_SHA256:-}" ] || echo "$PACK_SHA256  models/$PACK" | sha256sum -c >> $DL 2>&1 || { echo "SHA FAILED" >> $DL; exit 1; }
) &
DL_PID=$!
fail() { kill $DL_PID 2>/dev/null; die "$1"; }
# Tags that have no requirements.txt (0.8.0) make .venv in the build itself, with uv. The option is explicit
# because a build directory keeps an earlier OFF in its cache.
PYENV=()
if [ -e requirements.txt ]; then
  python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt || fail "Python environment"
else
  PYENV=(-DBASALT_PYTHON_ENV=ON)
fi
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=inkling2 -DCMAKE_CUDA_COMPILER=/usr/local/cuda-13/bin/nvcc "${PYENV[@]}" || fail "configure"
nice -n 10 cmake --build build -j 12 || fail "build"
[ -x bin/basalt ] || fail "no bin/basalt after the build"
[ -x .venv/bin/python ] || fail "no .venv/bin/python after the build"
ls -la bin/
wait $DL_PID || { tail -4 $DL; die "download or checksum (see $DL)"; }
tail -4 $DL
[ -e models/$PACK ] || die "no models/$PACK after the download"
ls -la models/
echo BUILD_DONE
