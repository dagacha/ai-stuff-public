# Four lanes, one table: gBench on Inkling and the missing VulcanBench and gBench cells

**Status:** results of 2026-12-11. No lane changed. No promotion.

**Dates:** 2026-12-11, 11:52 to 22:31 GMT. **Client:** one WSL2 host on the tailnet
(`office-windows`). It is not a serving host. **Receipts:**
[`configs/dgx-spark/receipts/benchmark-fill-2026-12-11/`](../../configs/dgx-spark/receipts/benchmark-fill-2026-12-11/)
(the files of the MSI lane are there too).

**Correction (2026-12-16):** the monotonic clock of the client ran about 10% fast, and the two
harnesses measure time with it. The figures below are as measured. Thus the gBench speeds that this
client measured are about 10% too low: the quick run is about 258 tok/s for Inkling (234.5 measured)
and about 49 tok/s for GLM production (44.2 measured). TTFT and TPOT are about 10% too high. The time
budgets of VulcanBench were about 9% short (1,800 s ended after about 1,640 s), so the 11/23 of Qwen
on v3 can be slightly low. Scores without a time limit do not change. Details, and the results of
Inkling on Basalt 0.8.0: [Inkling on Basalt](./report-msi-inkling-2-mini-basalt.md#clock-fault-on-the-tailnet-client).

This report adds eight results, so that four lanes have a value in each row of one table:

- gBench on the Inkling lane of the MSI: quick run, Golden Set, `mrcr`.
- gBench quick run on the GLM production lane.
- VulcanBench v1-carbyne on the Inkling lane, through pi.
- VulcanBench v1, v1-carbyne and v3 on the Qwen lane of the Spark head.

## The lanes

| Short name | Lane | Endpoint from the client |
|---|---|---|
| GLM 4bpw production | GLM-5.3-Flash EXL3 4bpw on two Sparks, TensorFold, served as `GLM-5.3-Flash-EXL3` | head proxy `:8888` |
| GLM 2.5bpw trial | GLM-5.3-Flash EXL3 2.5bpw on one Spark, trial of 2026-12-11, stopped | not used in this report |
| Inkling 2 Mini | Inkling 2 Mini pi-adapted NVFP4-MX8 on Basalt 0.5.7, MSI RTX 5090, effort `high`, served as `inkling-2-mini-basalt` | MSI bridge `:8100` |
| Qwen3.8 ThinkingCap | ThinkingCap-Qwen3.8-Flash-Next MLX 4-bit on the Spark head, TensorFold, thinking on, served as `Qwen3.8-Flash-Next` | head `:8889` |

## Result table

Bold cells are from this report. The other cells are from earlier reports (see
[Sources](#sources-of-the-other-cells)).

| Benchmark | GLM 4bpw production | GLM 2.5bpw trial | Inkling 2 Mini | Qwen3.8 ThinkingCap |
|---|---|---|---|---|
| tool-eval full, thinking on | 91 | 88 | 87 | 82 |
| tool-eval Hard Mode, thinking on | 80 | 70 | 53 | 73 |
| tool-eval Hard Mode, thinking on, seed 42 only | 70 | 70 | 53 | 73 |
| VulcanBench v1 (52) | 50 | 50 | 50 | **50** |
| VulcanBench v1-carbyne (22) | 18 | 16 | **20** | **21** |
| VulcanBench v3 (23) | 19 | 17 | 19 | **11** |
| gBench Golden Set (14) | 13 | 12 | **14** | 14 |
| gBench `mrcr`, limit 50, mean similarity | 91.8 | 85.3 | **84.6** | 81.5 |
| gBench quick (thinking off), output tok/s | **44.2** | 34.5 | **234.5** | 45.6 |

Read the table with these limits:

- **One run for most cells.** The GLM production lane gave 70 and 80 on Hard Mode with two seeds, and
  17 to 20 on carbyne in four draws. A gap of 10 Hard Mode points or 3 carbyne tasks is not proof of
  a difference.
- **GLM production, Hard Mode.** The first Hard Mode row shows 80 for this lane, the result of
  seed 43. The other lanes ran seed 42 only. The second row shows seed 42 for all lanes: there the
  Qwen lane leads with 73, and the two GLM lanes are equal at 70.
- **GLM production, carbyne.** The cell shows 18, the mean of four draws (17, 18, 20, 17).
- **tool-eval versions.** The Inkling scores are from tool-eval-bench 2.5.1.dev14. The other scores
  are from 2.1.0.
- **VulcanBench paths.** The Inkling runs went through the pi agent on harness `49a64e95`. The
  other lanes used the harness's own agent on `bc85af6`.
- **Carbyne grader.** Carbyne is graded against a rubric by a model. For each lane, that model is
  the lane's own model. A lenient grader gives a higher score.
- **`mrcr` items.** Only the two GLM lanes are known to have the same 50 items. The Inkling run
  got a different set, and the window of the Qwen run is not recorded. The
  [runbook](../RUNBOOK.md#gbench-on-the-head) permits a comparison of pooled scores only when the
  item keys match. Thus the `mrcr` row compares the two GLM lanes only. The Inkling and Qwen values
  are separate observations, and this report does not rank the lanes on them.
- **Client path.** The cells in bold used a client on the tailnet. The other gBench cells used a
  client on the serving host. The tailnet path adds to TTFT.

## 1. gBench on the Inkling lane

gBench 0.6.0, client on the tailnet, tokenizer from `thinkingmachines/Inkling-2-Mini` (the pi
adapter changes only attention weights). The lane was idle before the quick run.

| Run | Result | Time |
|---|---|---|
| `--preset quick`, thinking off | 234.5 output tok/s, TTFT P50 184 ms, TPOT P50 3.9 ms, 0 of 30 requests failed | About 1 minute |
| Golden Set, 14 checks | 14 of 14 passed | About 1 minute |
| `mrcr`, limit 50, thinking on, `GBENCH_MRCR_WINDOW=262144` | Mean similarity 84.6, 50 of 50 items scored | 20 minutes |

- **Quick run, thinking.** gBench sends `reasoning_effort: "none"` and
  `enable_thinking: false` in a default quick run. Thus this figure is for thinking off, not for
  the lane's default effort `high`.
- **Quick run, lengths.** The median prompt had 173 tokens: 45 above the nominal 128, for the
  system message that gBench adds for thinking off and for the chat template. gBench
  requested `ignore_eos` and observed 512 output tokens on all 30 requests. gBench sets
  `ignore_eos_honored` from these lengths only. It is not proof that Basalt obeys the flag: Basalt
  0.5.7 can still stop on the end-of-turn token. A rerun with shorter outputs is thus not
  necessarily a regression.
- **Quick run, P99.** TTFT and TPOT have 30 samples each, so their P99 values are not valid.
- **`mrcr` window.** The lane reports its window as `meta.n_ctx`, not as `max_model_len`, so the
  run set `GBENCH_MRCR_WINDOW`.
- **`mrcr` health.** No failed, empty, truncated or looping response. No prompt went over the
  window. 22 of the 50 answers were exact copies (44%).
- **`mrcr` bins.** The values are mean similarity, with 2 or 3 items for each bin. `tiktoken` was
  not installed, so gBench estimated the bins at 4 characters for each token. gBench marks the
  result as not comparable with published MRCR numbers.

| Tasks | 4k–8k | 8k–16k | 16k–32k | 32k–64k | 64k–128k | 128k–256k | 256k–512k |
|---|---|---|---|---|---|---|---|
| 2-needle | 99.98 | 98.65 | 99.95 | 100.0 | 99.97 | 99.88 | 96.6 |
| 4-needle | 100.0 | 99.95 | 99.95 | 100.0 | 99.09 | 99.96 | 52.3 |
| 8-needle | 99.97 | 99.62 | 100.0 | 67.4 | 36.9 | 3.4 | 40.1 |

Most of the loss is in the 8-needle tasks from 32k up. The longest 4-needle bin also drops, to
52.3 against 99.96 in the bin before it; that bin has 2 items. The sample is too small to call
either one a proven weakness.

The receipt `mrcr-eval-stripped.json` is a selection of fields from the result file, not a
complete trace without the texts. It keeps all aggregate fields. For each of the 50 items it
keeps 11 fields: the `sample_key` (for the item check of the runbook), the bin, the grade, the
exact-match flag and the health fields. It leaves out the message, response and reasoning texts
and 13 other fields for each item, such as the sample indices, the decode rate and
`max_tokens_sent`.

## 2. gBench quick run on the GLM production lane

Through the head proxy `:8888`, tokenizer from `Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold`.

| Run | Result |
|---|---|
| `--preset quick`, thinking off | 44.2 output tok/s, TTFT P50 537 ms, TPOT P50 21.6 ms, ITL P50 22.4 ms, 0 of 30 requests failed |

The lane's `/health` page showed no request in progress before and after the run, and its request
counter went up by exactly 30 (3,749 to 3,779). These readings are not in the receipts. The
median prompt had 163 tokens (35 above the nominal 128, for the system message and the template).
As for Inkling, gBench requested thinking off and `ignore_eos`, and
observed 512 output tokens on all 30 requests; the behaviour of the backend was not checked
separately.

## 3. VulcanBench v1-carbyne on the Inkling lane, through pi

Harness `49a64e95` with `configs/msi/pi-adapted-exl3/vulcanbench-pi-linux.patch`, pi 1.5.2,
concurrency 1, `--effort low`, `VULCANBENCH_PI_THINKING=off` (the server default, effort `high`,
applies). These are the arguments of `configs/msi/inkling2-mini-pi-adapted/gates.sh`, plus the
grader option below.

| Suite | Suite id | UTC span | Sum of task durations | Result | avg_total | Misses |
|---|---|---|---|---|---|---|
| v1-carbyne (22) | `suite-4dbfd847` | 16:08–16:18 | 622 s | **20/22** | 0.901 | `carbyne-atomic-transfer` (rubric score 0.6), `carbyne-lru-touch` (a blocking criterion failed) |

**Grader.** The pi path has no grader by default: the default grader is the `--model` value, and
`pi:local/...` is not a model provider. A first run without a grader gave 0 of 22 with the reason
`no grader provider (missing API key)`. That run is not a result, and it is not in the receipts. The run in the table added
`--judge-model openai:inkling-2-mini-basalt` with `OPENAI_BASE_URL` set to the lane. The grader on
this harness sends temperature 0.

## 4. VulcanBench on the Qwen lane

Harness `bc85af6` with the [extra-payload patch](../vulcanbench/patches/README.md), concurrency 1,
default budgets, `--no-judges`. The extra payload was
`{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"top_k":20}`: the sampling values of the lane,
with no thinking flag, so the server default (thinking on) applies.

| Suite | Suite id | UTC span | Sum of task durations | Result | avg_total |
|---|---|---|---|---|---|
| v1 (52) | `suite-8e06973f` | 15:58–17:33 | 6,255 s (1 h 44) | **50/52** | 0.916 |
| v1-carbyne (22) | `suite-4b6f1e9f` | 17:33–17:53 | 1,345 s (22 min) | **21/22** | 0.956 |
| v3 (23) | `suite-3b0dca01` (21 tasks) + 2 single-task runs | 17:53–21:44, then 21:45–22:31 | 15,238 s (4 h 14) for the 21 tasks, then 1,206 s and 1,806 s | **11/23** | 0.475 over the 21 tasks |

**Two clocks.** The UTC span is the difference of the suite's start and end timestamps. The task
durations are from the harness's monotonic clock. At concurrency 1 the sum must be smaller than
the span, but it is larger in each row (for v3: 4 h 14 against a span of 3 h 51). The two clocks
of this WSL2 client were not reconciled, so this report gives no elapsed suite total. To plan a
repeat, use the larger figure.

Misses:

- **v1:** `rs-borrow-split` and `ts-debounce`. In `rs-borrow-split` the model ended the run after
  16 model turns (the default limit of this task is 60), and neither of the two hidden tests
  passed. In
  `ts-debounce` the trace has a `budget_exceeded` event at model turn 8: 300 s time budget.
- **v1-carbyne:** `carbyne-atomic-transfer` (rubric score 0.6). Inkling missed the same task for
  the same reason: the answer changes `_balances` directly.
- **v3:** 12 misses, in three groups.

| Cause | Count | Tasks |
|---|---|---|
| Time budget used up before verification (1,800 s or 1,200 s) | 7 | `oss-sqlglot-qualify-lateral-star`, `oss-sqlglot-iso8601-nanos`, `oss-sqlglot-canonicalize-internal-names`, `oss-jiff-strftime-negpad`, `oss-semver-xrange-order`, `oss-flask-teardown-robust`, `oss-aiohttp-upgrade-deferred` |
| Tool call written as plain text, empty patch | 3 | `oss-packaging-range-prerelease-policy`, `oss-itertools-strip-prefix`, `oss-jiff-signdur-panic` |
| Empty reply at the 16,000-token limit, empty patch | 2 | `oss-networkx-leiden-communities`, `oss-pennylane-trotter-fragmented` |

The receipt `vulcanbench-qwen/v3-task-results.csv` has one line for each task, with the run
directory, the duration, the number of model turns and the outcome. The outcomes are read from the
traces, which are not in the receipts.

- **The clock.** 7 of the 12 misses are time-budget failures. On a lane at about 45 tok/s, v3
  measures speed as much as quality. The earlier Qwen3.8-Flash-Next lane showed the same
  mechanism: 10 of its 13 v3 misses with default budgets were wall-clock kills
  ([report](../tool-eval/report-single-dgx-spark-qwen38-flash-next-c1-thinking.md)).
- **Empty reply at the token limit.** In two tasks one model turn used the full `max_tokens` of
  16,000 and returned no content and no tool call. The harness took the empty content as the final
  answer and graded an empty patch. This is an effect of long thinking against the client's token
  limit, not a wrong patch.
- **Tool call as text.** In three tasks the model wrote `<tool_call><function=grep_code>...` (or
  `grep`) as normal content. By the UTC timestamps of the traces, that reply came 9.6 to 11.6 s
  after the task start. These tool names do not exist. The
  harness got no tool call, took the content as the final answer, and graded an empty patch. No
  other suite in the table showed this defect on this lane.
- **Two tasks ran outside the suite run.** `oss-flask-teardown-robust` and
  `oss-aiohttp-upgrade-deferred` could not start in the suite run, because their sandbox images
  were not built yet (see [Setup notes](#setup-notes-for-a-new-client-host)). They ran afterwards,
  one at a time, on the idle lane, with the same options and
  `--task <id> --tasks-root tasks/v3`. Both failed on the time budget.
- **Run id of the flask task.** The harness has a filter for secrets that replaces text of the
  form `sk-` plus 16 characters. The run id `oss-flask-teardown-robust-6f9810fc` has that form
  (`...fla` + `sk-teardown-robust-6f9810fc`), so the harness wrote `oss-fla[REDACTED]` into its own
  `summary.json`. The receipt is an unchanged copy. Its `replay_command` and artifact paths are
  thus not usable; the run directory on the client is `runs/oss-flask-teardown-robust-6f9810fc`.

## 5. What the table says

Observations, with the limits below the result table:

- **Coding suites.** v1 gave 50 of 52 for all four lanes. On v3, the GLM production lane and
  Inkling have 19, the GLM trial has 17, and the Qwen lane has 11. On carbyne, the Qwen lane and
  Inkling are highest (21 and 20), and the GLM trial is lowest (16), with the grader effect.
- **tool-eval.** On the full suite the order is GLM production 91, GLM trial 88, Inkling 87,
  Qwen 82. On Hard Mode at the shared seed 42, the Qwen lane leads with 73, the two GLM lanes have
  70, and Inkling has 53 (on a different tool-eval version). The GLM production lane has 80 with
  seed 43.
- **`mrcr`.** Between the two GLM lanes, which are known to have the same items, the production
  lane is ahead (91.8 against 85.3). The Inkling and Qwen values are not compared.
- **Speed.** On the single-stream quick preset with thinking off, Inkling on the RTX 5090 gave
  5.1 to 6.8 times the output rate of the three Spark lanes (234.5 against 45.6, 44.2 and 34.5
  tok/s, as measured). With the clock correction at the top of this report, the ratio is about 5.3
  to 7.5 (258 against 45.6, 48.6 and 34.5 tok/s). This is a ratio for this preset, not a general
  figure for the lanes.

A ranking on quality, as an opinion. It uses the tool-eval full suite and the three coding
suites. It does not use `mrcr` across lanes, and it does not use the seed-43 Hard Mode result:

1. **GLM 4bpw production.** Highest on the tool-eval full suite, equal-best on v1 and v3.
2. **Inkling 2 Mini.** Equal to rank 1 on v1 and v3, and 4 points lower on the full suite. One
   weak row: Hard Mode at 53, with the version difference above.
3. **GLM 2.5bpw trial.** Near rank 1 on the full suite, 2 tasks lower on v3.
4. **Qwen3.8 ThinkingCap.** Lowest on the full suite and on v3. Its Hard Mode score at seed 42 is
   the highest of the four, so a reader who gives Hard Mode a large weight can rank it higher.

Only the last place on the coding work is well supported: the v3 gap of the Qwen lane is 6 to 8
tasks, and 7 of its 12 misses are the clock. The size of the other gaps is uncertain. The only
repeated measurements are on the GLM production lane: four carbyne draws with a spread of 3 tasks,
and two Hard Mode seeds 10 points apart. No lane has a repeated v1, v3 or full-suite run, and the
carbyne gaps from the GLM trial to Inkling and to the Qwen lane (4 and 5 tasks) are larger than
that measured spread.

**The value of each VulcanBench suite.** In this table, v1 did not separate the four lanes,
carbyne put the Qwen lane first, and v3 was the only coding suite that separated the Qwen lane
from the other three. The historical records in the
[appendix](#appendix-nine-historical-records-for-the-suite-comparison) give only weak support
for a general rule. Over nine records, the spread is 9 tasks on v1, 4 on carbyne and 9 on v3,
and the rank correlation of v3 with the other suites is between −0.11 and 0.51. The v1 spread
comes from one record at 42 that was bound by the wall clock; the other eight are at 47 to 51.

## Setup notes for a new client host

The client host had no benchmark software. These points cost time:

- **Python.** `python3 -m venv` needs the `python3.12-venv` package on Ubuntu 24.04.
- **Docker address pool.** The host has a VPN that adds the routes `0.0.0.0/1` and `128.0.0.0/1`.
  The docker daemon then stops with `all predefined address pools have been fully subnetted`. A
  fixed bridge address in `/etc/docker/daemon.json` (`{"bip": "10.213.0.1/24"}`) fixes the start.
- **Docker builds.** With that VPN, containers on the bridge reach the tailnet but not the
  internet. Build the sandbox images with `docker build --network host`.
- **Sandbox images.** v1 and carbyne need `vulcanbench/sandbox:base` and `:rust`. v3 also needs
  `:node-ts`, `:flask-5928`, `:aiohttp-13016` and `:pennylane-9459`. Build all six before the
  first suite. A task with a missing image is recorded as a run error, not as a failed task.
- **`hf download`.** Give one `--include` for each pattern. With more than one pattern after one
  `--include`, the CLI takes the patterns as file names.
- **Single v3 task.** `--task` looks in `tasks/v1` by default. Use `--tasks-root tasks/v3`.

## Sources of the other cells

- **GLM 4bpw production, tool-eval:** 91 on the full suite, and 70 (seed 42) and 80 (seed 43) on
  Hard Mode, from the run of 2026-10-27 on recipe `bf5f945`, in §5 of
  [the TensorFold report](../tool-eval/report-2x-dgx-spark-glm-5.3-flash-exl3-tensorfold-ed026ef.md).
- **GLM 4bpw production, VulcanBench:** v1 50/52 and v3 19/23 from the gate of 2026-10-04 on
  recipe v1.5 with the stock checkpoint, and the four carbyne draws (17, 18, 20, 17) of the same
  checkpoint, in §5 of the same report. VulcanBench was **not** run again on `bf5f945`, which
  changed the parsing of tool calls. These cells are thus not evidence for the current recipe.
- **GLM 4bpw production, Golden Set and `mrcr`:** measured on 2026-12-11 for
  [the GLM 2.5bpw trial report](../tool-eval/report-single-dgx-spark-glm-5.3-flash-exl3-2.5bpw-tensorfold-1210.md).
- **GLM 2.5bpw trial:** all cells from the same trial report.
- **Inkling 2 Mini:** tool-eval, v1 and v3 from
  [the pi-adapted report](./report-msi-inkling-2-mini-pi-adapted.md).
- **Qwen3.8 ThinkingCap:** tool-eval from
  [the trial page](../../configs/dgx-spark/qwen38-thinkingcap-mlx4-trial.md). gBench from
  [the gBench page](../gbench/README.md).

## What the receipts do not show

These statements come from the session of the runs. The receipts do not prove them:

- **The loaded checkpoint.** The client had no shell on the serving hosts. The served name and
  the port stay the same after a rollback on each of the three lanes, so `/v1/models`
  does not identify the checkpoint. The checkpoint names in this report are from the lane pages,
  not from a check during the runs.
- **Idle lanes.** The `/health` and `/metrics` readings before the speed runs.
- **The discarded Inkling carbyne run** with no grader (0 of 22).
- **The causes of the VulcanBench misses.** They are read from the traces on the client.

## Not done

- `tau2` on the Inkling and GLM lanes.
- tool-eval-bench 2.1.0 on the Inkling lane, which would remove the version difference in the
  Hard Mode row.
- A second seed for the cells that have one run.
- The leaderboard in [`../README.md`](../README.md) is not changed.

## Reproduction

Before a repeat, make sure that each lane serves the checkpoint of this report. The served name
does not show it:

- **Inkling, on the MSI:** the pack is in the command line of the unit. Use the `/proc` command in
  [the pack page](../../configs/msi/inkling2-mini-pi-adapted/README.md#gates).
- **Qwen, on the head:** the model id is in the command of the container. Compare it with the
  command in [the trial page](../../configs/dgx-spark/qwen38-thinkingcap-mlx4-trial.md#serve).
- **GLM production:** after a rollback to vLLM, port `:8888` and the name `GLM-5.3-Flash-EXL3`
  stay, but the engine and the checkpoint differ. Run the read-only
  `~/glm-proxy/cutover.sh status` from
  [the GLM runbook](../../configs/dgx-spark/glm-5.3-flash-exl3-tensorfold.md#operations), and make
  sure that rank 0 on gn100 runs the TensorFold image with the stock 4bpw checkpoint.

gBench (see [the gBench page](../gbench/README.md) for the setup). The model has its chat template
in a separate file, `chat_template.jinja`. The Golden Set check for template leaks needs it, so the
download includes `*.jinja`:

```bash
W=/var/tmp/gbench-$USER; CKPT="$W/ckpt"
"$W/venv/bin/hf" download thinkingmachines/Inkling-2-Mini --local-dir "$CKPT" \
  --include "*.json" --include "*.jinja" --include "tiktoken/*"
ARGS=(--models "$CKPT" --served-model-id inkling-2-mini-basalt
      --remote-endpoint http://<msi>:8100/v1 --tokenizer "$CKPT")
gb() { PATH="$W/shim:$PATH" "$W/venv/bin/gbench" "${ARGS[@]}" "$@"; }
HF_HUB_OFFLINE=1 gb --preset quick --text-only --no-stress-test --results-dir ./results-perf
HF_HUB_OFFLINE=1 gb --golden-only --results-dir ./results-golden --golden-tasks <the 14 tasks of the gBench page>
GBENCH_MRCR_WINDOW=262144 gb --evals-only --evals mrcr --eval-limit 50 --eval-thinking \
  --max-output-tokens 32768 --results-dir ./results-evals
```

VulcanBench on the Qwen lane (`~/VulcanBench` at `bc85af6` with the extra-payload patch). Each
block calls the executable of its own checkout, because the two checkouts take different options:

```bash
cd ~/VulcanBench
export OPENAI_BASE_URL=http://<head>:8889/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"top_k":20}'
for s in v1 v1-carbyne v3; do
  .venv/bin/vulcanbench run --suite $s --model openai:Qwen3.8-Flash-Next --no-judges --max-concurrency 1
done
```

VulcanBench carbyne on the Inkling lane through pi (`~/VulcanBench-main` at `49a64e95` with the pi
patch; pi installed with `configs/msi/pi-adapted-exl3/install-pi-wsl.sh`; `models.json` as in
`configs/msi/inkling2-mini-pi-adapted/gates.sh`, with the base URL of the lane):

```bash
cd ~/VulcanBench-main
export VULCANBENCH_PI_NODE=$HOME/opt/node/bin/node
export VULCANBENCH_PI_CLI=$HOME/opt/pi/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js
export VULCANBENCH_PI_SHA256=$(sha256sum "$VULCANBENCH_PI_CLI" | cut -d' ' -f1)
export VULCANBENCH_PI_CONFIG=$HOME/opt/pi-config-inkling-pi PI_LOCAL_API_KEY=local VULCANBENCH_PI_THINKING=off
export OPENAI_BASE_URL=http://<msi>:8100/v1 OPENAI_API_KEY=local-dummy   # for the grader
M=inkling-2-mini-basalt
.venv/bin/vulcanbench run --suite v1-carbyne --max-concurrency 1 --model pi:local/$M --judge-model openai:$M \
  --agent-container --sandbox docker --effort low --no-judges --allow-dirty --fail-under 0
```

## Appendix: nine historical records for the suite comparison

The spread and the rank correlations in section 5 use these nine records. They are correlations
of historical records, not of measured lanes under equal conditions: each record is the best
result on record for a model, from different dates, seeds and harness versions.

- Six rows are from the leaderboard in [`../README.md`](../README.md) as of 2026-10-07.
- The Qwen3.8-Flash-Next row is **not** the leaderboard row. That row is a hybrid: its tool-eval,
  v1 and carbyne cells are from the TensorFold lane, and its v3 cell is from the vLLM NVFP4 lane.
  This table uses the vLLM lane's own five scores (85 / 77 and 42 · 19 · 10), which the
  leaderboard notes give. Its v1 result was bound by the wall clock (9 of 10 misses).
- The GLM vLLM TP=2 row is the earlier run that the leaderboard notes name.
- The GLM 2.5bpw trial row uses its thinking-on scores (88 / 70), like the other GLM rows. Its
  thinking-off scores on record are 91 / 80.

The correlation is Spearman's, with the mean rank for ties.

| Record | Full | Hard | v1 | Carbyne | v3 |
|---|---|---|---|---|---|
| GLM-5.3-Flash EXL3 TensorFold | 91 | 87 | 50 | 20 | 19 |
| ThinkingCap-Qwen3.8-27B EXL3 (MSI) | 92 | 63 | 51 | 19 | 16 |
| DeepSeek-V4-Flash-DSpark | 85 | 83 | 49 | 17 | 18 |
| DeepSeek-V4-Flash-0731 GA | 88 | 70 | 49 | 17 | 14 |
| DeepSeek-V4-Flash-Vision-Exp | 88 | 80 | 47 | 17 | 13 |
| Qwen3.8-27B NVFP4 vLLM | 91 | 67 | 50 | 18 | 13 |
| Qwen3.8-Flash-Next, vLLM NVFP4 lane | 85 | 77 | 42 | 19 | 10 |
| GLM-5.3-Flash EXL3 vLLM TP=2 | 91 | 80 | 49 | 16 | 17 |
| GLM-5.3-Flash EXL3 2.5bpw trial, thinking on | 88 | 70 | 50 | 16 | 17 |

| Suite | Lowest | Highest | Rank correlation with v3 |
|---|---|---|---|
| tool-eval full | 85 | 92 | 0.20 |
| tool-eval Hard Mode | 63 | 87 | 0.51 |
| v1 | 42 | 51 | 0.45 |
| v1-carbyne | 16 | 20 | −0.11 |
| v3 | 10 | 19 | — |

The result depends on the choice of records. With the hybrid leaderboard row for
Qwen3.8-Flash-Next (87 / 83 and 47 · 22 · 10), the v1 spread is 4 tasks and the correlations are
0.14, 0.34, 0.44 and −0.28. Nine records are too few to prove a property of the suites.
