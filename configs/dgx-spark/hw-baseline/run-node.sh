#!/usr/bin/env bash
# DGX Spark hardware baseline: NVMe (fio), CPU STREAM (membw.c), GPU STREAM (gpubw.cu).
# Run from any cwd on the node under test; sources are taken from this script's directory.
#   bash configs/dgx-spark/hw-baseline/run-node.sh            # full suite
#   SKIP_FIO=1 bash configs/dgx-spark/hw-baseline/run-node.sh # RAM/GPU only
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WORK=$(mktemp -d /tmp/hw-baseline.XXXXXX) || exit 1; trap 'rm -rf "$WORK"' EXIT
THREADS=${THREADS:-20}
H=$(hostname); echo "== $H  $(date -Is)"
lsblk -d -o NAME,MODEL,SIZE | grep nvme
cat /sys/class/nvme/nvme0/device/current_link_speed /sys/class/nvme/nvme0/device/current_link_width
free -g | sed -n 2p; df -h /tmp | tail -1

if [ -z "${SKIP_FIO:-}" ]; then
  command -v fio >/dev/null || { echo "fio not installed; install it or set SKIP_FIO=1" >&2; exit 1; }
  echo "-- fio seq (1M, QD32, 40 GiB file looped for 30 s: a working-set average, not a full-span sustain)"
  for m in write read; do
    fio --name=seq$m --rw=$m --bs=1M --size=40G --runtime=30 --time_based --iodepth=32 --ioengine=libaio --direct=1 --filename="$WORK/fio.test" 2>&1 | grep -E '^\s+(read|write):' || exit 1
  done
  echo "-- fio rand (4k, QD32 x 4 jobs, 15 s)"
  for m in randread randwrite; do
    fio --name=$m --rw=$m --bs=4k --size=8G --runtime=15 --time_based --iodepth=32 --numjobs=4 --group_reporting --ioengine=libaio --direct=1 --filename="$WORK/fio.test" 2>&1 | grep -E '^\s+(read|write):' || exit 1
  done
  rm -f "$WORK/fio.test"
fi

echo "-- CPU STREAM (membw.c)"
gcc -O3 -march=native -fopenmp "$SRC/membw.c" -o "$WORK/membw" || exit 1
echo "-- $THREADS threads"; OMP_NUM_THREADS=$THREADS "$WORK/membw"
echo "-- 1 thread";         OMP_NUM_THREADS=1 "$WORK/membw"

echo "-- GPU STREAM (gpubw.cu)"
nvcc -O3 -g -arch=sm_121 "$SRC/gpubw.cu" -o "$WORK/gpubw" || exit 1
"$WORK/gpubw"
