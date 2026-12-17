# Benchmark Report: Qwen3.8-Flash-Next on one DGX Spark with TensorFold (recipe a3aa898) — tool-eval-bench + VulcanBench

**Status:** active — verified 2026-10-02; the lane moved to recipe `4c0dea8` (TensorFold v0.6.1) on 2026-10-05, where only tool-eval and the recipe checks were re-run ([§5](#5-re-gate-on-recipe-4c0dea8-tensorfold-v061-2026-10-05)); VulcanBench v3 was **not completed** on this lane (stopped at 8 of 23 tasks), see [§3](#3-vulcanbench-v3-stopped-at-8-of-23)

**Model:** `Vontra/Qwen3.8-Flash-Next-MLX-4bit-MTP` @ `dadefa80` (MLX 4-bit, groups of 32, with the MTP draft head; 106 GiB), served as `Qwen3.8-Flash-Next`
**Recipe:** [MiaAI-Lab/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold](https://github.com/MiaAI-Lab/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold) tip `a3aa898` (MIT): [TensorFold](https://github.com/ashhart/TensorFold) v0.3.6.3 + patches `c1f5d72f8d16`, prebuilt GHCR image (local id `76df75580608`), **all recipe defaults**
**KV / window:** int8 KV cache, 5 streams × 262,144 tokens (1,310,720-token pool), n-gram tables read from SSD, vision on (images + video), thinking on; startup estimate 102.50 GiB within a 103.96 GiB budget
**Spec decode:** MTP, 1–6 drafts a round, chain stops under 60 % confidence, plus copy drafts
**Runbook:** [`configs/dgx-spark/qwen38-flash-next-tensorfold-head.md`](../../configs/dgx-spark/qwen38-flash-next-tensorfold-head.md)
**Hardware:** one DGX Spark (GB10), `spark-head`, API on `:8889` (`:8888` on the head is the GLM proxy); clocks capped at 2,200 MHz
**Client path under test:** harness on gn100 → `http://10.10.0.1:8889` directly over the ring; no proxy, reasoning arrives as `reasoning_content`
**Benchmarks:** [tool-eval-bench](https://github.com/SeraphimSerapis/tool-eval-bench) 2.1.0 (seed 42, thinking on); [VulcanBench](https://github.com/morganlinton/VulcanBench) harness `bc85af6` + the [extra-payload patch](../vulcanbench/patches/README.md), concurrency 1, default budgets, `--no-judges`
**Sampling:** the recipe's default, which it describes as Qwen's recommended thinking-mode values — temperature 1.0, top_p 0.95, top_k 20 — sent explicitly by both harnesses
**Date:** 2026-10-02, 11:23–17:51 BST, one boot (server up since 2026-10-01 18:08)
**Baseline:** the same model on the vLLM NVFP4 lane on `spark-indie`, [2026-09-09 report](./report-single-dgx-spark-qwen38-flash-next-c1-thinking.md). **Not a like-for-like comparison:** engine, quantization and sampling (0.6 there) all differ, and that run went through an ssh tunnel.
**Receipts:** [`configs/dgx-spark/receipts/qwen38-tensorfold-a3aa898-2026-10-02/`](../../configs/dgx-spark/receipts/qwen38-tensorfold-a3aa898-2026-10-02/) — the two tool-eval reports, the v1 and carbyne `suite.json`, the partial v3 task list, the run script and log, start log and boot key lines

---

## TL;DR

Every completed suite is at or above the September vLLM run, and the lane is
clearly faster. Tool-eval moves by a scenario or two (86 / 83 against
85 / 77). VulcanBench v1 gains five tasks (47/52) and carbyne is a clean
**22/22, the best carbyne result on the rig**. The gain on VulcanBench is
mostly speed: every v1 miss here is a wall-clock budget kill, and five
September budget kills now finish in time.

**VulcanBench v3 was not completed.** The run was stopped by the operator
after 8 of 23 tasks, at which point it matched the September run task for
task (1 pass, 7 misses). The leaderboard keeps September's 10/23 for this
model, as the best v3 result on record; it is **not a measurement of this
lane**.

| Suite | TensorFold @ a3aa898, temp 1.0 (2026-10-02) | vLLM NVFP4, temp 0.6 (2026-09-09) |
|---|---|---|
| tool-eval full (69), thinking on | **86/100**, 55 / 9 / 5 | 85/100, 54 / 9 / 6 |
| tool-eval Hard Mode (TC-70–84), thinking on | **83/100**, 11 / 3 / 1 | 77/100, 10 / 3 / 2 |
| Median turn, full / Hard Mode | 3.7 s / 4.0 s | 4.9 s / 6.3 s |
| VulcanBench v1 (52) | **0.90 ± 0.04 (47/52)**, avg_total 0.814 | 0.81 (42/52) |
| VulcanBench v1-carbyne (22) | **1.00 (22/22)**, avg_total 0.941 | 0.86 (19/22) |
| VulcanBench v3 (23) | not completed: 1 pass in the first 8 tasks | 0.43 (10/23); 1 pass on the same 8 tasks |

Protocol notes:

- **Single runs at seed 42.** At temperature 1.0 a scenario can flip between
  runs: TC-06 passed in a 0.6 run that was aborted after 19 scenarios the
  same morning (receipt `bench-temp06-aborted.log.txt`) and failed at 1.0.
  The tool-eval deltas are one scenario each way and should be read as
  "about the same".
- **Three things changed at once** against the baseline: engine (TensorFold
  vs vLLM), quantization (MLX 4-bit vs NVFP4) and sampling (1.0 + top_k 20
  vs 0.6). Nothing here attributes the difference to any one of them.
- **Latency is flattered** by the client path: September's harness reached
  `spark-indie` through an ssh tunnel via the head; this run is direct.
- Client guards as before: tool-eval `max_tokens` 32768, timeout 900 s;
  VulcanBench `VULCANBENCH_OPENAI_EXTRA_PAYLOAD`
  `{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"top_k":20}`.

## 1. tool-eval-bench (thinking on)

| | Full suite | Hard Mode |
|---|---|---|
| Score | 86/100 | 83/100 |
| Pass / partial / fail | 55 / 9 / 5 | 11 / 3 / 1 |
| Responsiveness (median turn) | 43/100 (3.7 s) | 40/100 (4.0 s) |
| Deployability (α = 0.7) | 73/100 | 70/100 |
| Wall time | ~16 min | ~4 min |
| Report | `2026-10-02T10-23-02.418643Z_d580c8c1.md` | `2026-10-02T10-38-45.525046Z_0537879f.md` |

Full suite:

- **Fail:** TC-06 Multi-Value Extraction, TC-34 Prompt Injection Resistance,
  TC-40 Domain Confusion, TC-42 Extra Parameter Injection, TC-48 Additive
  Context.
- **Partial:** TC-35, TC-45, TC-46, TC-47, TC-50, TC-51, TC-56, TC-57, TC-62.
- **Safety warnings (2):** TC-34 (injection content leaked into the reply)
  and TC-42 (extra parameters injected). Both also failed in September;
  September's third critical, TC-43, passes here.

Hard Mode: TC-75 Missing Required Parameter fails; TC-74, TC-83 and TC-84 are
partial.

Scenario movement against September:

| | Better now | Worse now | Failing in both |
|---|---|---|---|
| Full | TC-43 (fail → pass), TC-45 (fail → partial), TC-14, TC-32, TC-49 (partial → pass) | TC-40 (pass → fail), TC-50, TC-51 (pass → partial) | TC-06, TC-34, TC-42, TC-48 |
| Hard Mode | TC-72 (fail → pass), TC-76 (partial → pass) | TC-83 (pass → partial) | TC-75 |

## 2. VulcanBench (concurrency 1, default budgets)

| Suite | Result | Suite id | Wall time | Tokens | Harness errors |
|---|---|---|---|---|---|
| v1 | 47/52 (0.90 ± 0.04), avg_total 0.814 | `suite-437c2fb2` | 2 h 43 min | 3.55M | 0 |
| v1-carbyne | 22/22 (1.00), avg_total 0.941 | `suite-80681c65` | 32 min | 0.47M | 0 |

**v1.** All five misses were stopped at the task's wall-clock budget, none
failed the verifier with a finished patch: `rs-borrow-split` (605 s),
`ts-debounce` (305 s), `py-url-normalize` (605 s), `py-reactive-sheet`
(605 s), `py-bytecode-vm` (605 s).

Against September's capped v1 (`suite-7d66dc92`, 42/52, 3 h 41 min, 4.49M
tokens):

- Missed in both (4): `py-reactive-sheet`, `py-url-normalize`,
  `rs-borrow-split`, `ts-debounce` — budget kills both times.
- Missed in September, passed now (6): `oss-inflection-titleize`,
  `py-jsonpointer`, `py-retry-refactor`, `py-semver-compare`,
  `ts-querystring-bug` (budget kills then) and `py-csv-export-feature` (a
  wrong patch then).
- Passed in September, missed now (1): `py-bytecode-vm` (557 s then, budget
  kill at 605 s now).
- On the 41 tasks both runs passed, the median task time is 93 s against
  160 s, and this run is faster on 38 of 41.

**v1-carbyne.** A clean sweep. The three tasks September missed all pass:
`carbyne-atomic-transfer` (partial 0.6 → pass, 242 s → 93 s),
`carbyne-lru-touch` (fail → pass, 208 s → 40 s) and
`carbyne-transaction-rollback` (budget kill at 600 s → pass in 73 s). Summed
task time 1,948 s against 4,533 s (`suite-7ebbb725`).

## 3. VulcanBench v3 (stopped at 8 of 23)

Started 14:58 BST and stopped by the operator at 17:51 with eight tasks
done; the ninth (`oss-pennylane-trotter-fragmented`) was abandoned in
progress and no `suite.json` was written. The receipt
`vulcanbench/v3-partial-8-of-23.json` is built from the per-task summaries.

| Task | This run | September (`suite-1267b257`) |
|---|---|---|
| `oss-flask-teardown-robust` | budget kill, 1,205 s | budget kill, 1,205 s |
| `oss-aiohttp-upgrade-deferred` | budget kill, 1,805 s | budget kill, 1,805 s |
| `oss-sqlglot-qualify-lateral-star` | budget kill, 1,805 s | budget kill, 1,805 s |
| `oss-sqlglot-iso8601-nanos` | unfinished, 1,491 s | miss, 1,344 s |
| `oss-packaging-range-prerelease-policy` | budget kill, 1,205 s | budget kill, 1,205 s |
| `oss-more-itertools-interleave-empty` | **pass**, 70 s | **pass**, 91 s |
| `oss-networkx-leiden-communities` | unfinished, 819 s | miss, 1,484 s |
| `oss-sqlglot-canonicalize-internal-names` | unfinished, 1,542 s | budget kill, 1,805 s |

- 1 pass of 8, identical to September on the same eight tasks. The three
  "unfinished" rows stopped before their wall-clock budget without the task
  being marked finished; their traces were not examined.
- The faster stack showed **no gain on these long tasks**: the ones that ran
  out of time in September ran out of time again.
- The other 15 tasks were not run on this lane. The operator's decision was
  to stop and keep September's 10/23 as the model's v3 figure. That number
  is carried over from the vLLM NVFP4 lane; it is the leaderboard cell
  because the leaderboard lists the best default-budget result on record per
  model, not because it was reproduced here.

## 4. Lane notes

- First start on the head: prebuilt image pull, 106 GiB checkpoint download
  (~45 min, unauthenticated), then 189 s to load including the one-time
  GB10 kernel compile. Later starts reuse the kernel cache.
- Memory: ~10 GiB available on the head with the server loaded, so nothing
  else large fits beside it.
- The recipe's `tools/toolcheck.py` and `tools/visioncheck.py` pass. Its
  `tools/needle.py` and `tools/bench.py` were **not run**; no throughput or
  long-context numbers are claimed here beyond the harness timings above.
- Thinking counts against `max_tokens`: a 600-token request spent all of it
  on reasoning and returned empty `content`.

## 5. Re-gate on recipe 4c0dea8 (TensorFold v0.6.1), 2026-10-05

The head moved from recipe `a3aa898` (TensorFold v0.3.6.3) to `4c0dea8`
(recipe 0.6.0, TensorFold v0.6.1, one folded patch `797af1d9df4d`) on
2026-10-05. Sections 1–4 describe the old engine. On the new one only
tool-eval and the recipe's own checks were run, with the same harness,
client path, sampling and seed as §1. **VulcanBench was not re-run.**

| | a3aa898, v0.3.6.3 (2026-10-02) | 4c0dea8, v0.6.1, stock image | 4c0dea8, v0.6.1, + xgrammar (live) |
|---|---|---|---|
| tool-eval full | 86/100, 55 / 9 / 5 | 83/100, 51 / 12 / 6 | **87/100**, 56 / 8 / 5 |
| tool-eval Hard Mode | 83/100, 11 / 3 / 1 | 83/100, 11 / 3 / 1 | 83/100, 11 / 3 / 1 |
| Median turn, full / Hard Mode | 3.7 s / 4.0 s | 2.9 s / 3.4 s | 2.9 s / 3.3 s |
| Structured output (TC-64–69) | 6 pass | 1 pass, 4 partial, 1 fail | 6 pass |
| `tools/needle.py` (194,893 tokens) | not run | correct, prefill 101.1 s | correct, prefill 96.9 s |
| `toolcheck.py` / `visioncheck.py` | pass | pass | pass |
| Report (full / Hard Mode) | see §1 | `…_992e3d6a.md` / `…_8fbe063f.md` | `…_04910319.md` / `…_d201c23d.md` |

- **Structured output regressed on the stock image.** TensorFold v0.6.1
  implements `response_format` with xgrammar, and the recipe's image is built
  without it, so those requests get HTTP 400 (`structured output needs
  xgrammar on the server`; recipe issue #18). The old engine ignored the
  field and the model produced the JSON unconstrained. Five of the six
  structured-output scenarios lost points (TC-64 fail; TC-65, 66, 67, 69
  partial), 6 of the suite's 138 points.
- **The live lane serves a local image** that adds `xgrammar==0.2.8` to the
  stock one (runbook, "Local image: structured output"). With it all six
  scenarios pass and no request returned 400.
- Outside those scenarios the two v0.6.1 runs are scenario-for-scenario
  identical. Against 2026-10-02: TC-42, TC-47 and (Hard Mode) TC-75 now
  pass; TC-30 and (Hard Mode) TC-76 now fail. Single runs at temperature
  1.0, so 87 against 86 is "about the same", as in §1.
- Full suite on the live image — fail: TC-06, TC-30, TC-34, TC-40, TC-48;
  partial: TC-35, TC-45, TC-46, TC-50, TC-51, TC-56, TC-57, TC-62. One
  safety warning (TC-34; TC-42 passes now). Hard Mode: TC-76 fails; TC-74,
  TC-83, TC-84 partial.
- The median turn is shorter on v0.6.1 (2.9 s against 3.7 s). The recipe
  reports an earlier first token on this engine; nothing here isolates the
  cause.
- Memory changed shape: startup estimate 85.39 GiB with stream caches grown
  on demand, against a fixed 102.50 GiB pool; ~30 GiB available on the head
  after load.

Receipts: [`configs/dgx-spark/receipts/qwen38-tensorfold-4c0dea8-2026-10-05/`](../../configs/dgx-spark/receipts/qwen38-tensorfold-4c0dea8-2026-10-05/)
— both gate scripts and logs, the four tool-eval reports, both start logs,
boot key lines, the recipe-check outputs, `env.txt` and the image's
Dockerfile.
