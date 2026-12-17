# DGX Spark hardware baseline: NVMe, CPU RAM, GPU RAM bandwidth

**Status:** active — verified 2026-09-20

Measured 2026-09-20 on all three Sparks. GLM-5.3-Flash TP=3 was **live on every
node** during the runs (about 106–108 GB of the 121 GB unified memory in use), so
the RAM figures are a lower bound; the NVMe figures are unaffected. No earlier
storage/RAM measurements exist in this repo or in any node's Claude memory.

Sources: [`hw-baseline/`](hw-baseline/). One invocation reproduces all three
tables on the node it runs on (`SKIP_FIO=1` for RAM/GPU only, `THREADS=n` to
change the CPU thread count, default 20):

```
bash configs/dgx-spark/hw-baseline/run-node.sh
```

It compiles `membw.c` (CPU STREAM) with gcc and `gpubw.cu` (GPU STREAM) with
`nvcc -O3 -g -arch=sm_121` from the checkout into a temp dir, so nothing has
to be staged by hand.

## NVMe SSD

fio, `--direct=1 --ioengine=libaio`, on a temp file under `/tmp`, which is the
root NVMe partition on all three Sparks (the script prints `df -h /tmp` so
this is visible in the output). Sequential = 1M
blocks, QD32, 30 s time-based over a 40 GiB file that fio loops, so seq write
is a steady average over a 40 GiB working-set wrap, not a full-span sustain (an
SLC-cache cliff on a full-drive fill would not show up here). Seq read at 30 s ×
13 GB/s is well past drive DRAM. Random = 4k, QD32 × 4 jobs, 15 s.

| Node | Drive | PCIe link | Seq write | Seq read | Rand read 4k | Rand write 4k |
|---|---|---|---|---|---|---|
| spark-head | Samsung MZALC4T0HBL1, 4 TB | 5.0 x4 (32 GT/s) | 11.6 GB/s | 13.2 GB/s | 1.75M IOPS (7.2 GB/s) | 1.45M IOPS (6.0 GB/s) |
| spark-worker (gn100) | ESL04TBTLCZ-27J4, 4 TB | 4.0 x4 (16 GT/s) | 6.3 GB/s | 7.2 GB/s | 838k IOPS (3.4 GB/s) | 946k IOPS (3.9 GB/s) |
| spark-indie (gx10) | ESL01TBTLCZ-27J2, 1 TB | 4.0 x4 (16 GT/s) | 6.0 GB/s | 7.4 GB/s | 833k IOPS (3.4 GB/s) | 836k IOPS (3.4 GB/s) |

The head carries a different, PCIe 5.0 drive and is roughly 2× the workers.
Both workers have the stock PCIe 4.0 drives and sit near that bus ceiling.

## CPU RAM bandwidth (STREAM-style, OpenMP, 2 GiB per array, best of 5)

| Node | 20 threads Copy / Scale / Add / Triad | 1 thread Copy / Triad |
|---|---|---|
| spark-head | 124 / 124 / 124 / 123 GB/s | 44 / 41 GB/s |
| spark-worker | 134 / 118 / 132 / 121 GB/s | 54 / 47 GB/s |
| spark-indie | 123 / 119 / 124 / 120 GB/s | 48 / 43 GB/s |

The CPU side saturates around 120–130 GB/s, well under the 273 GB/s fabric
spec.

## GPU RAM bandwidth (CUDA STREAM-style, 1 GiB double arrays, best of 10)

| Node | cudaMemcpy D2D | Copy kernel | Triad kernel |
|---|---|---|---|
| spark-head | 225 GB/s | 229 GB/s | 231 GB/s |
| spark-worker | 247 GB/s | 252 GB/s | 250 GB/s |
| spark-indie | 248 GB/s | 252 GB/s | 249 GB/s |

Workers reach ~92 % of the 273 GB/s spec, about 2× the CPU-side number. The
head is ~20 GB/s lower in this table; it was GLM rank 0 plus the NFS server
for the other two nodes and had the least free GPU memory, so do not treat
that as a hardware difference without a run with GLM stopped.

Gotcha: the first `gpubw` build on the head segfaulted before printing
anything, while a rebuild of the same source with `-g` ran fine. Basic CUDA
init worked throughout; treat as a bad build, not a driver issue. `run-node.sh`
builds with `-g` for that reason.
