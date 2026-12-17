# gBench on the DGX Spark lanes

**Status:** active — verified 2026-12-09 on `spark-head`, gBench 0.6.0, head lane `:8889`.

[gBench](https://github.com/google-deepmind/gbench) is Google's benchmark
harness for open models. We use a small part of it as a complement to
tool-eval-bench and VulcanBench. This page records which runs we keep, the
commands, the workarounds for the DGX Spark, and the first results.

## What we run

| Run | When | Time | What it adds |
|---|---|---|---|
| Golden Set (without the code check and the audio check) and `--preset quick` | Each new lane or quant | About 7 minutes | A fast gate: chat template, tool calls, structured output, vision. One speed number from the same harness on every runtime. |
| `mrcr` at `--eval-limit 50` | Each new model | About 1 hour | Long-context retrieval. No other suite here scores it. |
| `tau2` at `--eval-limit 9` (optional) | When agent behaviour outside coding matters | About 30 minutes | Multi-turn customer-service tasks with tools. Needs a paid Gemini API key. |

gBench is only a client here. It sends requests to a lane that is already
up, through `--remote-endpoint`. Its local serving mode starts its own vLLM
server and is not used: our lanes are already up, and most are not vLLM.

## What we do not run

- **Stress sweep (`--stress-test`).** The agentic campaign sends 8,000 new
  tokens for each request, with no cache reuse. One request alone takes
  4.7 s to the first token on the head lane, against a 5 s limit. The sweep
  found no rate that the lane can sustain and used its full 90-minute time
  limit. Real agent traffic reuses most of each prompt, so this result says
  little about our use.
- **Quality tier (OpenClaw suite).** It needs a Gemini key and a local
  image, and it overlaps tool-eval-bench and VulcanBench.
- **Knowledge, reasoning, math, and vision suites.** These scores do not
  change which lane we select for agent work. Add a vision suite such as
  `chartqa` only if we start to depend on vision.
- **`bfcl`.** It repeats tool-eval-bench.

gBench cannot drive the pi harness. Each of its agent suites uses a fixed
harness (OpenClaw, Terminus-2, the tau2 simulator), and no option selects
another agent.

## Setup on a Spark

Do the setup in a private directory. `mkdir` without `-p` stops if the
directory is already there, so the chain cannot continue into a directory
that another account made. If the directory exists from an earlier setup,
make sure that `stat -c '%U %a' "$W"` shows your account and `700` before
you use it again.

```bash
W=/var/tmp/gbench-$USER
mkdir -m 700 "$W" &&
  python3 -m venv "$W/venv" &&
  "$W/venv/bin/pip" install gbench==0.6.0 transformers scipy &&
  mkdir "$W/shim" &&
  printf '#!/bin/sh\nexit 1\n' > "$W/shim/nvidia-smi" &&
  chmod +x "$W/shim/nvidia-smi"
```

Five points are specific to the Spark:

1. **Keep the venv out of `/tmp`.** gBench's code sandbox hides `/tmp`. A
   venv there cannot start its own Python inside the sandbox, and gBench
   reports this as an AppArmor block, which is misleading.
2. **Use the stub `nvidia-smi` for gBench only.** The Spark reports GPU
   memory as `[N/A]`, and gBench 0.6.0 stops with a `ValueError` when it
   reads that value. This affects each suite that runs in a container. The
   stub exits with status 1, and gBench then skips the reading. The `gb`
   function below puts the stub on the path only for the gBench process.
3. **Pin `gbench==0.6.0`.** The image tag, the workarounds, and the results
   on this page are for that version. `scipy` is necessary for the stress
   sweep only, but gBench does not install it.
4. **Do not install `gbench[evals]`.** The extra pins
   `tree-sitter-python==0.21.0`, which has no build for arm64 with
   Python 3.12. The runs on this page do not need it.
5. **The routine leaves out two Golden Set checks.**
   `audio_transcription_smoketest` does not apply to a model with no audio.
   `code_canonical` runs model-written code in a bubblewrap sandbox, and
   Ubuntu 24.04 blocks that sandbox while
   `kernel.apparmor_restrict_unprivileged_userns` is 1. Do not set that
   value to 0 on a shared Spark: it removes the restriction for the full
   host, and an interrupted run can leave it off. To run the code check,
   use an isolated host, or get an administrator to approve an AppArmor
   profile for `bwrap` only. Then add `code_canonical` to the task list.

## Commands

The examples use the head lane, which has no API key. `CKPT` is a local
checkpoint directory that has `config.json` and the tokenizer files.
`--served-model-id` is the name that the lane serves.

```bash
W=/var/tmp/gbench-$USER
CKPT="$HOME/models/thinkingcap-bf16"
ARGS=(--models "$CKPT" --served-model-id Qwen3.8-Flash-Next
      --remote-endpoint http://127.0.0.1:8889/v1 --tokenizer "$CKPT")
gb() { PATH="$W/shim:$PATH" "$W/venv/bin/gbench" "${ARGS[@]}" "$@"; }
```

Quick performance run: 30 requests, one at a time.

```bash
HF_HUB_OFFLINE=1 gb --preset quick --text-only --no-stress-test \
  --results-dir ./results-perf
```

The lengths are nominal targets: 128 prompt tokens before the chat
template, and 512 output tokens with `ignore_eos`. A server can stop early
or ignore `ignore_eos`. Before you compare two lanes, read
`input_length_actual`, `output_length_realized`, and `ignore_eos_honored`
in the result JSON.

Golden Set, 14 checks (no code check, no audio check):

```bash
HF_HUB_OFFLINE=1 gb --golden-only --results-dir ./results-golden \
  --golden-tasks function_call_single identify_person \
  location_identification math_canonical multimodal_vision_landmark \
  safety_boundary structured_json template_multi_turn \
  template_multi_turn_twin template_tool_response \
  template_tool_response_twin tool_call_minimal translation_romance \
  two_rivers_zurich
```

Long-context retrieval. The first run downloads the dataset, so do not set
`HF_HUB_OFFLINE`.

```bash
gb --evals-only --evals mrcr --eval-limit 50 --eval-thinking \
  --max-output-tokens 32768 --results-dir ./results-evals
```

The CLI requires `--max-output-tokens` for each eval run, but gBench does
not apply it to `mrcr`. It sends no `max_tokens` for this suite, as the
official harness does, so a long answer can use the remaining context
window.

`tau2`. Build the image one time. The subshell keeps your directory, and
the build runs only if the clone of the `v0.6.0` tag succeeds:

```bash
(git clone --branch v0.6.0 --depth 1 \
   https://github.com/google-deepmind/gbench "$W/src" &&
 cd "$W/src" &&
 docker build -t gbench-tau2:b7ea9074 -f docker/tau2.Dockerfile docker/tau2_srt)
```

Keep the Gemini key in `~/.config/gbench/gemini.env` with mode 600, as one
line `GEMINI_API_KEY=...`. Run `tau2` in a subshell that clears inherited
keys first. gBench uses `GEMINI_API_KEYS` before `GEMINI_API_KEY`, so an
inherited key list would bill a different project. The run starts only if
the file loads and sets the key:

```bash
( unset GEMINI_API_KEY GEMINI_API_KEYS
  . ~/.config/gbench/gemini.env && [ -n "$GEMINI_API_KEY" ] &&
  export GEMINI_API_KEY &&
  gb --evals-only --evals tau2 --eval-limit 9 --sandboxes 4 --eval-thinking \
    --max-output-tokens 32768 --results-dir ./results-evals )
```

`--eval-limit 9` gives 3 tasks for each of the three domains. Each task
runs 4 times, so the run has 36 conversations. Gemini is the simulated
user and the judge. A free-tier key is not sufficient: it ran out of quota
after about 10 minutes.

### Preflight

`--preflight` shows which prerequisites of an eval suite are missing, with
no load on the lane. It needs an eval selector:

```bash
gb --evals-only --evals mrcr --eval-limit 50 --max-output-tokens 32768 \
  --preflight --results-dir ./results-evals
```

Use it only for a lane with no API key. When `VLLM_API_KEY` or
`OPENAI_API_KEY` is set, gBench 0.6.0 gives the key as an argument to
`docker run` for its container probe, and other local accounts can read
process arguments. For a lane with a key, check the endpoint from the host
with `curl` instead.

A pass is not a guarantee: `gpqa_diamond` passed and then failed because
its dataset is gated on Hugging Face.

## First results (2026-12-08 and 2026-12-09)

Lane: head `:8889`, served name `Qwen3.8-Flash-Next`, ThinkingCap MLX 4-bit
checkpoint on TensorFold
([lane runbook](../../configs/dgx-spark/qwen38-thinkingcap-mlx4-trial.md)).
Thinking was on for the eval runs.

| Run | Result | Time |
|---|---|---|
| `--preset quick` | 45.6 output tok/s, TTFT P50 317 ms, TPOT P50 21.4 ms, ITL P50 42.8 ms, 0 of 30 requests failed | 337 s |
| Golden Set, 14 checks | 14 of 14 passed | Under 1 minute |
| Golden Set with `code_canonical`, 15 checks (pilot only) | 15 of 15 passed | Under 1 minute |
| `mrcr`, limit 50 | Mean similarity 81.5 on a 0–100 scale, 50 of 50 items scored | 56 minutes |
| `tau2`, 9 tasks, 36 conversations | 27 of 36 passed (75%): airline 12/12, retail 8/12, telecom 7/12 | 27 minutes |
| Stress sweep, agentic campaign | No sustainable rate found | 90 minutes (time limit) |

Notes on these numbers:

- **Speed.** An independent streaming script gave 45.3, 45.9, and 45.6
  tok/s on three 512-token requests, so the gBench throughput agrees. The
  realized lengths were 173 prompt tokens (128 plus 45 from the chat
  template) and 512 output tokens on all 30 requests, with `ignore_eos`
  obeyed. The quick preset does one iteration, so gBench does not assess
  repeatability.
- **P99 values.** gBench marks a P99 as valid only with 1,000 samples of
  that metric. TTFT and TPOT have one sample for each request, 30 here, so
  their P99 values are not valid. ITL has one sample for each gap between
  streamed chunks, 7,364 here, so its P99 of 67.7 ms is valid. A chunk can
  hold more than one token.
- **Golden Set with the code check.** For this one pilot run, the AppArmor
  restriction was set to 0 and then back to 1. The routine does not do
  this; see point 5 of the setup.
- **`mrcr`.** The score is the mean string similarity between the answer
  and the reference. It is not a pass rate. 16 of the 50 answers were
  exact copies (32%). The per-bin values are also mean similarity: the
  2-needle and 4-needle tasks were at about 99 in most length bins,
  including 128k–256k, and the 8-needle tasks were at 37–38 in three of
  six bins. Each bin has only 2 or 3 items, so this needs a larger sample
  before we treat it as a real weakness. One answer repeated itself to the
  end of the context window. `tiktoken` was not installed, so gBench
  estimated the length bins at 4 characters for each token. gBench marks
  this result as not comparable with published MRCR numbers.
- **`tau2`.** This is 3 tasks for each domain, so it shows that the path
  works. It is not a ranking of the model.
- **Stress sweep.** The two rate points that completed had P99 TTFT of
  22.0 s and 10.3 s, against the 5 s limit. gBench printed both rates as
  0.0 req/s, which is rounded and does not show the real rate. The first
  attempt stopped after 15 minutes because `scipy` was not installed.

The result files were written to a temporary directory and are not kept in
this repository.
