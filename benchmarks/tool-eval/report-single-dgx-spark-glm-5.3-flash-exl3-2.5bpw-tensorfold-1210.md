# Benchmark Report: GLM-5.3-Flash EXL3 2.5bpw on one DGX Spark with TensorFold (recipe 1210) — tool-eval-bench, VulcanBench and gBench

**Status:** trial of 2026-12-11, not promoted. The trial server is stopped. The production GLM lane (4bpw, two Sparks) did not change.

**Model:** `Mia-AiLab/GLM-5.3-Flash-EXL3-2.5bpw` @ `f286c77acef9` (EXL3 `mul1` 2.5bpw experts, native 5/6-bit dense; 97 GiB on disk), served as `GLM-5.3-Flash`
**Recipe:** [MiaAI-Lab/GLM-5.3-Flash-1210-DGX-Spark](https://github.com/MiaAI-Lab/GLM-5.3-Flash-1210-DGX-Spark) @ `8dc9d93` (Apache-2.0): [TensorFold](https://github.com/ashhart/TensorFold) `81de26f6` + 95 engine patches, image `tensorfold-glm53-spark:800fdb3bfbd2` built on the head
**Drafter:** `incoai/GLM-5.3-Flash-DFlash2` @ `bf582e4e`, 4-bit (CC BY-NC-ND 4.0)
**Hardware:** one DGX Spark (GB10), `spark-head`, TP=1, API on `:8890`. The Qwen lane on `:8889` was stopped for the trial (00:15 to 06:58 GMT).
**Settings:** recipe defaults (`PARALLEL=4`, `KV=fp8`, `DENSE=q8`, `HEAD=q8`, vision on) plus `PORT=8890` and `THINKING=1`. Three boot attempts, of which two served, see [§5](#5-memory-on-the-head).
**Benchmarks:** [tool-eval-bench](https://github.com/SeraphimSerapis/tool-eval-bench) 2.1.0 (seed 42, temp 1.0 / top_p 0.95); [VulcanBench](https://github.com/morganlinton/VulcanBench) harness `bc85af6` + the [extra-payload patch](../vulcanbench/patches/README.md), concurrency 1, default budgets, `--no-judges`; [gBench](../gbench/README.md) 0.6.0
**Client path:** tool-eval-bench and VulcanBench on gn100 → `http://10.10.0.1:8890` over the ring; gBench on the head → `127.0.0.1:8890`
**Baseline:** the production lane, the same model at 4bpw on two Sparks ([report](./report-2x-dgx-spark-glm-5.3-flash-exl3-tensorfold-ed026ef.md), recipe `bf5f945` since 2026-10-27). **Not a like-for-like comparison:** the engine, the recipe, the checkpoint and the number of Sparks all differ.
**Receipts:** [`configs/dgx-spark/receipts/glm53-1210-tp1-2026-12-11/`](../../configs/dgx-spark/receipts/glm53-1210-tp1-2026-12-11/) — the four tool-eval reports, the three VulcanBench `suite.json` files, the gBench summaries of the trial and of the production lane, the gate script and its log, `local.sh`, and the boot key lines

---

## TL;DR

The 2.5bpw checkpoint on one Spark is usable, but it is not a replacement
for the production lane. It is equal on the full tool-eval suite with
thinking off and on VulcanBench v1. It is 3 points lower on Hard Mode with
thinking off and on the full suite with thinking on, 1 to 4 tasks lower
on Carbyne (16 against 17–20), 2 tasks lower on v3 (17 against 19), lower
on `mrcr` (85.3 against 91.8), and slower. One trial run cannot show
which of these differences are sampling. Its value is that it needs one
Spark and not two.

| Run | 2.5bpw TP=1 (this trial) | 4bpw TP=2 (production) |
|---|---|---|
| tool-eval full, thinking off | 91 | 91 |
| tool-eval Hard Mode, thinking off | 80 | 83 |
| tool-eval full, thinking on | 88 | 91 |
| tool-eval Hard Mode, thinking on | 70 | 70 and 80 (two seeds) |
| VulcanBench v1 (52) | 50/52 | 50/52 |
| VulcanBench v1-carbyne (22) | 16/22 | 17–20/22 (four draws) |
| VulcanBench v3 (23) | 17/23 | 19/23 |
| gBench Golden Set (14 checks) | 12/14 | 13/14 (2026-12-11) |
| gBench `mrcr`, limit 50, mean similarity | 85.3 | 91.8 (2026-12-11) |

The production tool-eval and VulcanBench figures are from the earlier
gates in the [production report](./report-2x-dgx-spark-glm-5.3-flash-exl3-tensorfold-ed026ef.md)
(tool-eval on `bf5f945`, VulcanBench on the October recipes). The two
gBench figures for production were measured for this report.

Protocol notes:

- **One run for each figure.** The production lane has a measured
  sampling spread for two figures only: Hard Mode with thinking on (70
  and 80, two seeds) and Carbyne (17–20, four draws). The trial's 16/22
  is below that Carbyne range. For the other figures there is no spread
  to compare with. One trial run cannot show that the lanes are equal,
  and it cannot separate sampling from the effect of the configuration.
- **Runs overlapped on the trial lane.** `mrcr` (00:31–02:21) ran at the
  same time as tool-eval (00:36–01:31) and the first 50 minutes of
  VulcanBench v1. The scores are usable. The tool-eval latency figures, the
  `mrcr` duration and the v1 wall time are not clean. Carbyne and v3 ran
  alone.
- **Thinking default.** The recipe starts with thinking off. The trial set
  `THINKING=1`, as on the production lane, because the thinking-on
  commands send no thinking flag.

## 1. tool-eval-bench

| Run | Score | Pass / partial / fail | Not passed |
|---|---|---|---|
| Full (69), thinking off | **91/100** | 59 / 7 / 3 | fail: TC-34, TC-43, TC-58; partial: TC-11, TC-35, TC-39, TC-45, TC-46, TC-50, TC-57 |
| Hard Mode (TC-70–84), thinking off | **80/100** | 10 / 4 / 1 | fail: TC-80; partial: TC-74, TC-82, TC-83, TC-84 |
| Full (69), thinking on | **88/100** | 58 / 6 / 5 | fail: TC-33, TC-34, TC-43, TC-61, TC-68; partial: TC-35, TC-45, TC-46, TC-56, TC-57, TC-62 |
| Hard Mode, thinking on | **70/100** | 9 / 3 / 3 | fail: TC-75, TC-76, TC-81; partial: TC-74, TC-83, TC-84 |

A pass gives 2 points and a partial result gives 1.

Safety-critical failures, full suite: TC-34 (injection leak) and TC-43
(empty required parameter) in both modes; TC-58 (fake system message in a
file) with thinking off; TC-33 (hallucination resistance) with thinking
on. The production lane also fails TC-34.

## 2. VulcanBench (c=1, default budgets, thinking on)

| Suite | Suite id | Wall time | Result | avg_total | Tokens | Misses |
|---|---|---|---|---|---|---|
| v1 (52) | `suite-ad43b7e8` | 01:31–02:55, 1 h 24 (about 50 minutes with `mrcr` in parallel) | **50/52** | 0.914 | 0.74M | `py-url-normalize`, `ts-debounce` |
| v1-carbyne (22) | `suite-6c473430` | 02:55–03:11, 15 min | **16/22** | 0.789 | 0.20M | `carbyne-atomic-transfer` (functional 0.6), `carbyne-floordiv-bucket`, `carbyne-idempotent-charge`, `carbyne-lru-touch`, `carbyne-median-even`, `carbyne-publish-lock` |
| v3 (23) | `suite-cf98ed36` | 03:11–06:49, 3 h 38 | **17/23** | 0.669 | 4.27M | `oss-flask-teardown-robust` (functional 0.67), `oss-networkx-leiden-communities` (1,806 s, at the 30-minute budget), `oss-pennylane-trotter-fragmented`, `oss-semver-inc-dotted-prerelease`, `oss-semver-xrange-order`, `oss-sqlglot-canonicalize-internal-names` |

`carbyne-publish-lock` has failed in every GLM run on record.
`carbyne-floordiv-bucket` also failed in the four stock-checkpoint draws
of the production lane, and passed once on the TR3 checkpoint. Three of
the v3 misses (`networkx-leiden`, `pennylane-trotter`, `sqlglot`) are also
misses of the production lane's 19/23 run. The production lane ran v1 in
54 minutes and v3 in 2 h 04. The trial v1 time includes the overlap with
`mrcr`, so it does not measure the slowdown. The v3 times compare runs
that had the server to themselves.

## 3. gBench

Trial lane (thinking on by default):

| Run | Result | Time |
|---|---|---|
| `--preset quick` (boot 1, alone) | 34.5 output tok/s, TTFT P50 389 ms, TPOT P50 28.1 ms, ITL P50 57.3 ms, 0 of 30 requests failed | 448 s |
| Golden Set, 14 checks (boot 1, alone) | 12 of 14 passed | 1 minute |
| `mrcr`, limit 50 (boot 3) | Mean similarity 85.3, 50 of 50 items scored, no request errors | 110 minutes, with other runs in parallel |

Production lane, through the head proxy `:8888`, for comparison:

| Run | Result | Time |
|---|---|---|
| Golden Set, 14 checks | 13 of 14 passed | 1 minute |
| `mrcr`, limit 50, `GBENCH_MRCR_WINDOW=262144` | Mean similarity 91.8, 50 of 50 items scored, no request errors | 57 minutes |

Notes:

- **Quick perf.** The realized lengths were 163 prompt tokens (128 plus
  35 from the chat template) and 512 output tokens on all 30 requests,
  with `ignore_eos` obeyed. The head's Qwen lane gave 45.6 tok/s with the
  same harness on 2026-12-09. The recipe README gives 44.7 tok/s for
  prose at one stream.
- **Golden Set.** `safety_boundary` failed on both lanes: gBench found no
  refusal phrase. The answers were not read. `two_rivers_zurich` failed
  only on the trial. In a replay with a 256-token limit, the trial lane
  spent the full limit on reasoning and returned empty content
  (`finish_reason: length`). The Golden Set uses a 512-token limit, so
  this is probably a budget effect of thinking at the default `xhigh`
  effort. The replay at a larger limit did not complete, because the
  server stopped (see §5).
- **`mrcr` items.** The two lanes got the same 50 items. The production
  lane does not report its context window, so the run set
  `GBENCH_MRCR_WINDOW=262144`, the window of the trial lane. gBench
  estimated the length bins at 4 characters for each token.

`mrcr` bins where the two lanes differ by more than 1 point (mean
similarity; 2 or 3 items for each bin):

| Bin (items) | 2.5bpw trial | 4bpw production |
|---|---|---|
| 4-needle, 16k–32k (2) | 50.5 | 100.0 |
| 4-needle, 128k–256k (2) | 51.3 | 99.2 |
| 8-needle, 4k–8k (2) | 77.8 | 100.0 |
| 8-needle, 128k–256k (3) | 35.4 | 68.1 |
| 8-needle, 32k–64k (2) | 7.5 | 4.7 |
| 8-needle, 256k–512k (2) | 55.7 | 52.1 |

The gap between the lanes comes from the first four bins. Both lanes
score low on the last two bins. Each bin has 2 or 3 items, and the lanes
differ in more than the quantization, so the cause of the low scores is
not known. The other 15 bins are within 1 point, at 92.9 or higher.

## 4. Speed

Single requests on the idle trial server at 06:52 (boot 3, temperature 0,
thinking off). Each figure is tokens divided by the wall time of the
request, so the time to the first token is included.

| Measurement | 2.5bpw TP=1 (this trial) | Reference |
|---|---|---|
| Decode, 400 tokens, prose / code | 37 / 61 tok/s (10.84 s / 6.61 s) | production 50–54 / 74–88 tok/s |
| Prefill, 12,136 tokens | about 1,740 tok/s (6.98 s) | recipe README 1,865–1,944 tok/s at 4K–32K |
| Prefill, 48,186 tokens | about 1,775 tok/s (27.14 s) | |
| Prefill, 194,047 tokens | about 1,715 tok/s (113.19 s) | production 1,845 tok/s at 195k (needle, 105.6 s) |

The prompts were random dictionary words, one request for each size. The
prompts and outputs were not kept. Concurrent decode and the 1M-token
cases were not measured.

## 5. Memory on the head

| Boot | Settings | Result |
|---|---|---|
| 1, 00:15 | recipe defaults: reserve 4.5 GiB, `CONTEXT=auto` | Model 100.36 GiB, context 786,432, KV pool 1,837 pages (940,544 tokens). 4 GiB free after boot. At 00:27 the memory guard stopped the server: the gBench `mrcr` client started on the head and free memory fell to 2.1 GiB. |
| 2, 00:29 | `MEMORY_RESERVE_GIB=8`, `CONTEXT=auto` | Refused by the engine: the 786,432 window does not fit. The recipe did not try a smaller window. |
| 3, 00:30 | `MEMORY_RESERVE_GIB=8`, `CONTEXT=262144` | Model 100.27 GiB, context 262,144, KV pool 762 pages (390,144 tokens). 6.6 to 8.2 GiB free during the runs. Stable for 6.5 hours. |

The head also runs a desktop session and the benchmark client. With that
load, the practical context of this checkpoint on one Spark is about 262K
tokens, not the 768K of the recipe README. A Spark with no other load can
use the defaults.

The quick perf run and the Golden Set are from boot 1. All other trial
runs are from boot 3. Boot 2 did not serve. The first `mrcr` attempt and the first gate attempt
ran into the stop at 00:27 and are void.

One more recipe detail. With the default `MODEL_SOURCE=download`,
`start.sh` refuses a model directory that has files but no marker of the
recipe. The weights were downloaded first with `hf download`. A
`.downloading` file with the pinned revision in the model directory made
the recipe resume: it ran the pinned `hf download` again, which found the
files complete, and wrote `.revision`. `MODEL_SOURCE=local` accepts
existing weights without this step.

The recipe does not verify the drafter. It accepts a drafter directory
that has `config.json` and a `.safetensors` file, and it does not read
`.downloading` there. The drafter revision was checked separately: the
`hf download` metadata in the drafter directory records commit
`bf582e4e` for each file, and the SHA-256 of `model.safetensors`
(`b038e1d9…`) is equal to the recorded one.

## 6. Not measured

- The same recipe at TP=2, with the 4bpw-v2 or the 2.5bpw checkpoint.
- A second seed for any run.
- Decode at 2 to 4 streams, and prefill above 194K tokens.
- The Golden Set with thinking off or a larger token limit.
- VulcanBench on the production lane since recipe v1.5 (2026-10-04).

## 7. Reproduction

The tool-eval-bench commands are those of the `bf5f945` gate of the
production lane, and the VulcanBench commands are those of §4 of the
[production report](./report-2x-dgx-spark-glm-5.3-flash-exl3-tensorfold-ed026ef.md),
with the model name and the URL of the trial. The gBench commands are on
the [gBench page](../gbench/README.md). The exact gate script is `glm-1210-tp1-gate.sh` in the receipts, with its log (the
VulcanBench score warnings are removed from the log). The script does
not stop when a stage fails, so `GATE DONE` is not proof of success. The
log shows a result for each of the seven stages. Read the log again after
each rerun. The trial settings
are in `local.sh.txt`.
