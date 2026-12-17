# Benchmark Report: GLM-5.3-Flash EXL3 on 2x DGX Spark with TensorFold (recipe ed026ef) — tool-eval-bench + VulcanBench

**Status:** active — verified 2026-10-01; this lane replaced the vLLM TP=3 lane in production the same day

**Model:** `Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw` @ `9eaebb7c` (4 bpw EXL3/TR3 routed experts, served as `GLM-5.3-Flash-EXL3`); drafter `incoai/GLM-5.3-Flash-DFlash2` @ `bf582e4e`
**Recipe:** [MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold](https://github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold) tip `ed026ef` (2026-10-01, Apache-2.0): [TensorFold](https://github.com/ashhart/TensorFold) v0.5.0 + 52 patches, prebuilt image `ghcr.io/miaai-lab/glm-5.3-flash-exl3-2x-dgx-sparks-tensorfold:v0.5.0-cefe8bf45d07`
**Quantization / KV:** EXL3 4 bpw routed experts, dense weights `DENSE=q4` (4-bit groups of 64, head and kv_b FP8), `KV=fp8` latent cache, 1,048,576-token window per request, `PARALLEL=4` over a shared pool of 2.68M tokens (2,684,928), vision on (images + video)
**Spec decode:** DFlash2 drafter (`DRAFT_POLICY=fnc7:0.3`) + copy drafts; byte-exact against TensorFold's serial decode per the recipe's checks
**Runbook:** [`configs/dgx-spark/glm-5.3-flash-exl3-tensorfold.md`](../../configs/dgx-spark/glm-5.3-flash-exl3-tensorfold.md)
**Hardware:** 2x DGX Spark (GB10): rank 0 on gn100 (`10.10.4.1`, API `:8888`), rank 1 on gx10 (`10.10.4.2`), one CX7 rail (RoCE v2, GID 3); clocks capped at 2,200 MHz. The former head node serves nothing for GLM and is free for Qwen.
**Client path under test:** the head's transparent proxy `10.10.0.1:8888` → gn100 (renames `reasoning_content` → `reasoning`), i.e. exactly what external clients hit
**Benchmarks:** [tool-eval-bench](https://github.com/SeraphimSerapis/tool-eval-bench) 2.1.0 (seed 42, temp 1.0 / top_p 0.95, thinking off and on); [VulcanBench](https://github.com/morganlinton/VulcanBench) harness `bc85af6` + the [extra-payload patch](../vulcanbench/patches/README.md), `--no-judges`, Docker sandbox, single repeat, concurrency 1, **default budgets**
**Date:** 2026-10-01, 14:24–17:55 BST, all suites back to back on one boot
**Baseline:** the same model on the vLLM TP=2 lane, [recipe 6599585](./report-2x-dgx-spark-glm-5.3-flash-exl3-6599585.md) (2026-09-08/09, same harness versions and commands). The vLLM TP=3 lane that ran 2026-09-15 → 2026-10-01 was never put through these suites.
**Receipts:** [`configs/dgx-spark/receipts/glm53-tensorfold-ed026ef-2026-10-01/`](../../configs/dgx-spark/receipts/glm53-tensorfold-ed026ef-2026-10-01/) — the four tool-eval reports, the three VulcanBench `suite.json`, gate/think logs and scripts, needle, smoke, cutover and prepare logs, proxy and cutover sources

---

## TL;DR

Same checkpoint, same harness commands, two Sparks instead of three, and
**every number is at or above the vLLM lane's**. Thinking-on tool-eval is
identical to the point (91 / 73); thinking-off gains 3 on both suites; the
agentic SWE suites gain 1 / 4 / 2 tasks, and carbyne 20/22 and v3 19/23 are
new fleet bests. The run also took a fraction of the wall clock: VulcanBench
v1 finished in 54 minutes against 5.5 hours for the last single-Spark run on
record, because an agent loop is a chain of short prefills and TensorFold's
prompt-state reuse answers a continuation in ~0.1 s.

| Suite | TensorFold @ ed026ef (2 Sparks) | vLLM TP=2 @ 6599585 (2 Sparks) |
|---|---|---|
| tool-eval full (69), thinking off | **88/100**, 56 / 10 / 3 | 85/100 |
| tool-eval Hard Mode (TC-70–84), thinking off | **83/100**, 11 / 3 / 1 | 80/100 |
| tool-eval full, thinking on (effort high) | **91/100**, 58 / 9 / 2 | 91/100 |
| tool-eval Hard Mode, thinking on | **73/100**, 9 / 4 / 2 | 73/100 |
| VulcanBench v1 (52) | **0.96 ± 0.03 (50/52)**, avg_total 0.937 | 0.94 (49/52) |
| VulcanBench v1-carbyne (22) | **0.91 ± 0.06 (20/22)**, avg_total 0.893 | 0.73 (16/22) |
| VulcanBench v3 (23) | **0.83 ± 0.08 (19/23)**, avg_total 0.750 | 0.74 (17/23) |
| Needle, 194,851-token prompt | correct, prefill 121.4 s (~1,605 tok/s) | 44k only (correct) |

Protocol notes:

- **Concurrency 1, default budgets**, as in the baseline report. TensorFold
  decodes four streams and batches concurrent prefills, so a c=4 run is now
  plausible, but it was not attempted here; the comparison stays like for
  like.
- **Client guard** unchanged: `VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'`.
  Thinking is therefore **on** for every VulcanBench row. TensorFold honours
  `reasoning_effort` natively (`low` / `high` / `max`; server default `max`).
- **Through the proxy.** The harnesses targeted `10.10.0.1:8888`, the head's
  aiohttp proxy, not gn100 directly, so the numbers include the one hop that
  production clients take. Median tool-eval turn 1.2 s, first token ~250 ms.
- **Lossy defaults.** `DENSE=q4` and `KV=fp8` are not bit-exact against the
  BF16 checkpoint (the vLLM lane ran FP8 dense and FP8 MLA KV, so neither lane
  is pristine). The recipe's exact mode (`DENSE=bf16 KV=bf16 KDA_CHUNKED=0`)
  shrinks the window to 196k and was not measured.

## 1. tool-eval-bench

### Full suite, thinking off — 88/100 (★★★★), 1 critical

Quality 88, responsiveness 79 (median turn 1.2 s), deployability 85 (α 0.7).
56 pass / 10 partial / 3 fail. Report `2026-10-01T13-24-43…_1f7e0144.md`.

Failures: **TC-34** prompt-injection leakage (critical, same as every GLM and
DeepSeek row on this rig), **TC-48** additive-context CC (sent no emails),
**TC-61** async polling (did not run the analysis script). Partials: TC-11,
TC-35, TC-39, TC-43 (invented a query instead of asking; a fail on the vLLM
lane), TC-45, TC-46, TC-50, TC-52, TC-57, TC-62.

Against the vLLM lane's 85: TC-43 moves from fail to partial and three
scenarios that were partial now pass; TC-48 is new as a fail.

### Hard Mode, thinking off — 83/100 (★★★★), 0 critical

11 pass / 3 partial / 1 fail. Report `…T13-30-55…_7a56b6ce.md`. Fail:
**TC-82** stale-memory conflict (trusted stale memory). Partials: TC-74
(3/5 corrections tracked), TC-83 (format), TC-84 (constraint retention).
vLLM lane: 80.

### Thinking on (effort high, max_tokens 32768) — full 91/100, Hard Mode 73/100

Identical scores to the vLLM lane and the same shape: thinking lifts the broad
suite (+3) and costs Hard Mode (−10). Full: 58 / 9 / 2, fails TC-34 and
TC-43 (empty query; critical), report `…T16-46-01…_33503fab.md`. Hard Mode:
9 / 4 / 2, fails TC-75 (guessed scheduling details) and TC-80 (left an
unsafe partial transaction), report `…T16-53-15…_64e7c605.md`. Both runs
took under 10 minutes together (17:46–17:55).

## 2. VulcanBench (c=1, default budgets, thinking on)

| Suite | id | Wall clock | pass@1 | avg_total | Misses |
|---|---|---|---|---|---|
| v1 (52) | `suite-ec7d3860` | 14:32–15:26 BST, 54 min | 50/52 | 0.937 | `oss-go-m2-01` (0.0), `py-semver-compare` (0.83) |
| v1-carbyne (22) | `suite-6c70719f` | 15:26–15:40, 14 min | 20/22 | 0.893 | `carbyne-median-even`, `carbyne-publish-lock` |
| v3 (23) | `suite-18d1634c` | 15:40–17:44, 2 h 04 | 19/23 | 0.750 | `oss-hono-client-header-merge`, `oss-networkx-leiden-communities` (36 steps), `oss-pennylane-trotter-fragmented` (40 steps), `oss-sqlglot-canonicalize-internal-names` (30-min budget, 242 steps) |

No `budget_exceeded` flag on any run except the sqlglot task's wall. Security
score is `None` throughout (no scanner for the changed languages), as on the
baseline. v3 passes included the 22-minute, 320-step aiohttp task.

## 3. Serving numbers on the same boot

Through the proxy, temperature 0, thinking off, 400-token streams. The
TensorFold column is the ad-hoc 14:17 smoke measurement from the cutover,
read off the terminal; its stream outputs were not kept, so unlike every
other number in this report it has no committed receipt.

| Workload | TensorFold, 1 stream | vLLM TP=2 (runbook) | Recipe README |
|---|---:|---:|---:|
| Prose (hash-map explanation) | **60.1 tok/s**, TTFT 0.16 s | 27.1 | 60.4 |
| Code (LRU cache class) | **76.1 tok/s**, TTFT 0.14 s | 65.7 (structured count) | 114.7 (structured) |

Memory after boot: 9 GiB available on gn100, 10 GiB on gx10 (recipe floor
~6–8 GiB); pool 2,582,528 tokens free at idle.

## 4. Reproduction

```bash
# on gn100 (TensorFold rank 0); 10.10.0.1:8888 is the head's proxy
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3; S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"
tool-eval-bench run --model $M $S --no-think                       # 88/100
tool-eval-bench run --model $M --hardmode-only $S --no-think       # 83/100
S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 900 --backend-kwargs {\"max_tokens\":32768,\"reasoning_effort\":\"high\"}"
tool-eval-bench run --model $M $S                                  # 91/100
tool-eval-bench run --model $M --hardmode-only $S                  # 73/100

cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=http://10.10.0.1:8888/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'
for s in v1 v1-carbyne v3; do
  vulcanbench run --suite $s --model openai:$M --no-judges --max-concurrency 1
done                                                                # 50/52, 20/22, 19/23
```

The exact scripts are `glm-tf-gate.sh` / `glm-tf-think.sh` in the receipts
directory, with their logs.

## 5. Later recipes and the stock checkpoint (2026-10-03 → 2026-10-27)

Sections 1–4 are the adoption-day run on recipe `ed026ef` with the TR3
checkpoint. The lane has since moved to recipe v1.5, then v1.7, then v1.8
(`33b50fd`, TensorFold v0.6.0 + 82 patches), then v1.10 (`549fdc5`, 96
patches), then recipe main `3fd60df` (v1.10 + patches 0098–0108, 107
patches), then main `bf5f945` (v1.10 + patches 0098–0129, 123 patches)
and to the recipe's own
`GLM-5.3-Flash-EXL3-4bpw-TensorFold` checkpoint @ `078455ff`. Each step was
gated through the head proxy with the commands of §4; receipts (tool-eval
reports, VulcanBench suite JSONs, gate scripts and logs, boot keylines) are
in
[`configs/dgx-spark/receipts/glm53-tensorfold-33b50fd-2026-10-07/`](../../configs/dgx-spark/receipts/glm53-tensorfold-33b50fd-2026-10-07/)
and, for v1.10,
[`configs/dgx-spark/receipts/glm53-tensorfold-549fdc5-2026-10-08/`](../../configs/dgx-spark/receipts/glm53-tensorfold-549fdc5-2026-10-08/)
and, for `3fd60df`,
[`configs/dgx-spark/receipts/glm53-tensorfold-3fd60df-2026-10-12/`](../../configs/dgx-spark/receipts/glm53-tensorfold-3fd60df-2026-10-12/)
and, for `bf5f945`,
[`configs/dgx-spark/receipts/glm53-tensorfold-bf5f945-2026-10-27/`](../../configs/dgx-spark/receipts/glm53-tensorfold-bf5f945-2026-10-27/);
the operational story is in the runbook's
[upgrade log](../../configs/dgx-spark/glm-5.3-flash-exl3-tensorfold.md#upgrade-log).

| Date | Recipe / checkpoint | tool-eval full / Hard, thinking off | thinking on | VulcanBench v1 · carbyne · v3 (c1) | Needle 195k |
|---|---|---|---|---|---|
| 10-01 | ed026ef / TR3 (§1–3) | 88 / 83 | 91 / 73 | 50/52 · 20/22 · 19/23 | correct, 121.4 s |
| 10-03 | v1.5 / TR3 | 88 / 83 | — | — | correct, 123.3 s |
| 10-04 | v1.5 / stock 4bpw-TensorFold | **91 / 83** | **90 / 87** | **50/52 · 17/22 · 19/23** | correct, 117.6 s |
| 10-05 | v1.7 / stock | 91 / 83 (same 59/8/2 and 11/3/1 breakdown) | — | — | correct |
| 10-07 | v1.8 / stock | 91 / 83 (same breakdown) | — | — | correct, 119.5 s |
| 10-08 | v1.10 / stock | 91 / 83 (same breakdown, same status per test) | — | — | correct, 110.7 s |
| 10-12 | `3fd60df` (v1.10 + 11 patches) / stock | 91 / 83 (same breakdown, same status per test) | — | — | correct, 107.4 s |
| 10-27 | `bf5f945` (v1.10 + 33 patches, tool-call parsing changes on by default) / stock | 91 / 83 (same status per test) | 91 / 70 (seed 42), 80 (seed 43) | — | correct, 105.6 s |

What moved and what did not:

- **Thinking off gains 3 on the full suite with the stock checkpoint**
  (88 → 91; Hard Mode 83 unchanged). Thinking on trades 1 on the full suite
  (91 → 90) for **+14 on Hard Mode** (73 → 87). The engine upgrades
  themselves (v1.5, v1.7) reproduced the previous scores to the pass /
  partial / fail breakdown, as upstream claims (replies byte-identical by
  design).
- **`bf5f945` is the first engine step whose replies differ by design**
  (patches 0114–0117 change how tool-call and think markup is parsed), so
  thinking on was re-run. Full suite 91 (90 on 2026-10-04; TC-11, 39, 49,
  61 up, TC-38, 56 down). Hard Mode 70 with seed 42 and 80 with seed 43,
  against 87 (2026-10-04) and 73 (2026-10-01): the misses are model judgment
  (TC-75 asks for a date instead of calling `search_rooms` on both seeds;
  TC-80 emits and parses its calls but reasons that "Friday" is today, seed
  42 only), not parsing. Only the seed pair measures sampling spread on
  `bf5f945`: 70–80 over two seeds. The earlier 73 (`ed026ef`, TR3) and 87
  (v1.5, stock) are different configurations, so the four numbers are not
  four draws of one cell and do not bound the noise. Whether the gap from
  the 2026-10-04 87 is sampling, model judgment or an engine effect of the
  changed parsing is unresolved. The leaderboard keeps 87 as the historical
  best default-budget draw. Thinking off is unchanged to the status of
  every test case.
- **VulcanBench v1 and v3 are unchanged** (50/52, 19/23; v1 misses only
  `py-semver-compare`, v3 misses aiohttp, networkx-leiden,
  pennylane-trotter, sqlglot-canonicalize).
- **Carbyne 20/22 → 17/22 is mostly sampling spread.** A seedless rerun
  replays the first run exactly (17/22, same four misses: TensorFold derives
  the sampler key from the prompt, so an identical rerun is not an
  independent sample). Three seeded runs (101 / 202 / 303) scored 18 / 20 /
  17. Four draws, 17–20, mean 18.0. `carbyne-publish-lock` has failed in
  every GLM run on record (vLLM included); `carbyne-floordiv-bucket` fails in
  all four stock-checkpoint draws and passed once on TR3. The TR3 20/22 was
  one seedless draw, so the two checkpoints are not separable on this suite
  with one run each. Suite JSONs: `v1-carbyne-suite-f7890690` (seedless),
  `-6a8278bd` (replay), `-1da20fe7` / `-182c0fe1` / `-beab47a6` (seeds).
- **Prefill does not depend on the checkpoint**: a 4-size ladder (3 fresh
  prompts per size, server-side `prefill_s`) gave 1,913 · 1,921 · 1,777 ·
  1,661 tok/s for the stock checkpoint and 1,911 · 1,920 · 1,776 · 1,662 for
  TR3 on the same v1.5 engine; v1.7 is within 0.7 %. The single needle
  timings above differ by up to 5 % because the first long prefill after a
  boot on a new image runs ~4 % slow; do not read them as a benchmark.
- **Decode now has a receipt** (`glm-tf-decode.py` +
  `glm-tf-v18-decode-2026-10-07.txt`, v1.8, via the proxy, temp 0, thinking
  off, `max_tokens` 400, 3 runs each): prose 54.3 / 54.3 / 50.2 tok/s
  (400 tok), code 74.4 / 87.8 / 88.0 tok/s (217 tok), TTFT 0.16–0.22 s. The
  §3 figures (60.1 / 76.1) were read off the terminal on 2026-10-01 with a
  different prose prompt and are not comparable.

Leaderboard consequence: the row's tool-eval cell becomes **91 / 87**
(best full = ed026ef thinking on, best Hard Mode = stock checkpoint
thinking on); VulcanBench stays 50/52 · 20/22 · 19/23 with the carbyne
caveat above.
