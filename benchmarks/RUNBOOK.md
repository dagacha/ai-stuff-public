# How to run the benchmarks

**Status:** active — verified 2026-12-11 on `spark-head` and gn100
(`spark-worker`), against a GLM-5.3-Flash trial lane on the head.

This page gives one standard command set for each benchmark, so that a
second operator or agent can start a run without the old receipts. Each
benchmark is only a client: it sends requests to a lane that is already up.
The lane runbooks in [`configs/`](../configs/) tell you how to start a lane.

## Where the harnesses are

| Benchmark | Host | Location | Version |
|---|---|---|---|
| tool-eval-bench | gn100 | `~/.local/bin/tool-eval-bench` (uv tool) | 2.1.0, git commit `8d5c48a` (12 commits after the `v2.1.0` tag) |
| VulcanBench | gn100 | `~/VulcanBench`, venv `.venv` | commit `bc85af6` + the [extra-payload patch](./vulcanbench/patches/README.md) |
| gBench | head | `/var/tmp/gbench-$USER` | 0.6.0, see the [gBench page](./gbench/README.md) |

gn100 and gx10 are the two ranks of the production lane (DeepSeek V4.1 Flash
since 2026-12-16, GLM before). Each has
5 to 10 GiB of free memory. Thus gn100 can be a client for a lane on a
different host, but it cannot serve a second model.

From gn100, the lanes on the head are at `10.10.0.1` over the ring:
`:8888` is the GLM proxy and `:8889` is the Qwen lane.

## Before you start

1. Make sure that the lane answers: `curl -s $URL/v1/models`. Use the
   `id` in the reply as the model name.
2. Find the lane's thinking default. The thinking-on commands below do not
   send a thinking flag, so they use the server default. If the default is
   off, start the lane with thinking on, or the "thinking on" rows will
   measure thinking off.
3. Look for a run that is already in progress on the same lane
   (see [Parallel runs](#parallel-runs)).
4. Start long runs with `nohup setsid ... &` and a log file, so that a
   closed ssh session does not stop them.

## tool-eval-bench (on gn100)

Four runs: the full suite and Hard Mode, each with thinking off and on.
Set `URL` and `M` for the lane first, for example
`URL=http://10.10.0.1:8888 M=GLM-5.3-Flash-EXL3`.

```bash
(
[ -n "$URL" ] && [ -n "$M" ] || { echo "set URL and M" >&2; exit 1; }
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=$URL
S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"
tool-eval-bench run --model $M $S --no-think
tool-eval-bench run --model $M --hardmode-only $S --no-think
tool-eval-bench run --model $M $S
tool-eval-bench run --model $M --hardmode-only $S
)
```

The parentheses make the check stop the four runs when a variable is not
set, also when you paste the block into an interactive shell.

The `run` subcommand is in the build on gn100, but not in the `v2.1.0`
tag. Both report version 2.1.0. On an install from the tag, remove the
word `run` from the four commands.

- Time: about 1 hour for the four runs on a GLM lane (2026-12-11).
- Output: each run prints `Quality: N/100` and writes a report below
  `./runs/<year>/<month>/` in the directory where you start it.
- Use the sampling values that the model's lane uses. The values above are
  the GLM values. The Qwen gates also sent `--top-k 20`.
- Some earlier gates added `--timeout 900` and
  `--backend-kwargs '{"max_tokens":32768,"reasoning_effort":"high"}'` to
  the thinking-on runs. Compare a new result only with a run that used the
  same options.
- The source for the options of a run is its gate script and the
  "Run Context" table in its report, not the text of the lane page. For
  example, the GLM lane page says "effort high, `max_tokens` 32768" for
  the `bf5f945` gate, but the
  [gate script](../configs/dgx-spark/receipts/glm53-tensorfold-bf5f945-2026-10-27/gate-scripts/glm-tf-bf5f945-gate.sh)
  sent neither. Without `--backend-kwargs`, tool-eval-bench 2.1.0 sends
  `max_tokens` 4096.

## VulcanBench (on gn100)

Three suites at concurrency 1 with the default budgets and no judges.

`--no-judges` turns off only the `human_like` judge ensemble. A task with
a `rubric` or `agentic` grader (for example `carbyne-atomic-transfer`) is
still graded by a model, and by default this is the model under test.
That grade can decide if the task passes. Thus a comparison of two models
also changes the grader. Say so in the report.

```bash
cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=$URL/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'
for s in v1 v1-carbyne v3; do
  vulcanbench run --suite $s --model openai:$M --no-judges --max-concurrency 1
done
```

- Time: 3 to 6 hours for the three suites. v3 is the longest.
- Output: each suite ends with a line `pass@1=... over N tasks`. Multiply
  to get the pass count (for example 0.7391 over 23 tasks is 17/23).
- The extra payload sets the sampling and a `max_tokens` limit. Without
  the patch, the harness sends temperature 0 and no limit.
- Each task has a wall-clock budget. A slow lane fails tasks on time, not
  only on quality. Do not use `--override-budgets` for a leaderboard row.
- For a model that needs its reasoning kept across tool calls (DeepSeek V4.1),
  apply the [echo-reasoning patch](./vulcanbench/patches/README.md) and set
  `VULCANBENCH_ECHO_REASONING=1`. Say so in the report.
- Scores have spread. Carbyne gave 17 to 20 of 22 on four draws of the
  same GLM checkpoint. One run is not proof of a small difference.

## gBench (on the head)

Use the commands on the [gBench page](./gbench/README.md): Golden Set and
`--preset quick` for each new lane or quant, `mrcr` for each new model.
Additions since 2026-12-11:

- **`/tokenize` burst.** Before `mrcr` starts, gBench sends many large `/tokenize` calls (291 calls
  in about 9 seconds in our run). On the DeepSeek lane this stopped the production server. Run `mrcr`
  there only through [`replay.py`](../configs/dgx-spark/receipts/dsv41-1214-2026-12-15/replay.py). It
  sends these calls one at a time, and it stops the run if a node has low memory or sends no samples.
- **Context window.** `mrcr` stops with `INFRA REQUIRED` when the lane
  does not report `max_model_len` in `/v1/models` (the GLM production lane
  does not). Set `GBENCH_MRCR_WINDOW` to the served window in tokens.
  For lanes that you compare, use one value that is not larger than the
  smallest served window. The same value does not guarantee the same
  items: gBench counts the borderline prompts with the tokenizer of each
  lane, then draws the sample from the prompts that fit. Before you
  compare pooled scores, make sure that the two runs scored the same
  items. Each run writes one result file,
  `results-evals/<timestamp>/eval_mrcr_*.json`, with one `sample_key`
  for each item. Set `A` and `B` to the result files of the two runs:

  ```bash
  jq -n --slurpfile a "$A" --slurpfile b "$B" '
    def k: [.sample_traces[] | select(.scoring_excluded != true) | .sample_key] | sort;
    ($a[0] | k) as $x | ($b[0] | k) as $y | ($x | length) > 0 and $x == $y'
  ```

  This prints `true` only when the two runs scored the same items. It
  stops with an error when a file is missing. If it does not print
  `true`, report the scores separately. For a
  per-bin comparison, the keys in that bin must be the same and the two
  results must have the same `mrcr_bins_tokenizer`.
- **Client memory.** The gBench client uses about 2 GiB when `mrcr`
  starts. See the next section if the client runs on the host that serves
  the model.

## Memory on a host that serves the model

A Spark has one memory pool for the host and the GPU. The TensorFold
recipes fill it down to a reserve (`MEMORY_RESERVE_GIB`), and a memory
guard stops the server when free memory stays below 2.5 GiB.

On 2026-12-11 a GLM trial on the head with the default 4.5 GiB reserve had
4 GiB free after boot. The start of `mrcr` on the same host took it below
the guard's floor, and the server stopped in the middle of the run. With
`MEMORY_RESERVE_GIB=8` (and a smaller `CONTEXT` to fit), the host kept
6.6 GiB or more free and the runs completed.

Thus, before you run a client on a serving host, make sure that
`free -g` shows 6 GiB or more available. If not, raise the reserve, or
run the client from a different host.

## Parallel runs

- **Different lanes: permitted.** A run from gn100 against the Qwen lane
  and a run from the head against the GLM lane do not disturb each other's
  scores.
- **Same lane: scores only.** Two runs on one lane share its streams. The
  quality scores stay usable, but the latency and wall-time figures do
  not. Say so in the report. One exception: a tool-eval-bench request
  that waits longer than `--timeout` gives its scenario 0 points. After
  a shared run, look in the report for scenarios that failed with an
  error such as a timeout. If there are any, do that run again on an
  idle lane. gBench `mrcr` does not give 0 for a request without a
  reply: it removes the item from the mean. After a shared `mrcr` run,
  look for traces with `scoring_excluded` in the result file. If there
  are any, do the run again on an idle lane.
- **Speed runs: always alone.** Run `--preset quick`, decode tests, and
  prefill tests on an idle lane.
- **VulcanBench: alone on its lane.** Its tasks have wall-clock budgets,
  so load from a second run can change the pass count.
- **Production lanes.** A benchmark on a production lane slows the lane
  for its users. `mrcr` sends prompts up to the size of
  `GBENCH_MRCR_WINDOW`. With a window of 262144 it sends prompts of up
  to 256K tokens for 1 to 2 hours. The GLM production lane serves
  1,048,576 tokens, and with that value the prompts are up to four
  times as large. On a production lane, set 262144 unless you planned
  the larger load.

## After the run

- Stop each process that you started, and only those.
- If you stopped a lane to make room, start it again and make sure that
  it answers.
- Put the report in its suite directory and link it from
  [`README.md`](./README.md). Keep the gate script and its log with the
  lane's receipts.
