# MSI RTX 5090: Inkling 2 Mini on Strata 0.2.19

**Status:** NOT production, not a candidate as tested. ThinkingCap-Qwen3.8-27B EXL3 stays the
production model. Production was stopped for this pilot from 13:50 to 15:54 GMT and restored
automatically (`qwen38-exl3.service` active, 8100 bridge healthy, 26.3 GiB).

**Date:** 2026-11-22. **Hardware:** MSI, RTX 5090 32 GB, WSL2, driver 617.42.
**Scripts:** `configs/msi/inkling2-mini-strata/`. The run used the versions of commit `8a0e969`. The
versions there now have the corrections from the review of PR #151 and have not run on the GPU.

## Summary

`thinkingmachines/Inkling-2-Mini` is a 26.4B-parameter looped mixture-of-experts model (3.4B active
per token, text and image input, up to 1M context, Apache-2.0). Strata 0.2.19
(`Niko1221/Strata`, released the same day) added an engine for it, `strata-inkling` 0.1.65, and three
quantized packs. We ran the lossless pack, SQ-20 (19.35 GB), with the vision shard.

The model runs here and is fast, but through pi it is behind production, and this Strata build has
several practical problems:

- tool-eval-bench: 84 full / 70 Hard Mode, against 88 / 63 for production. Hard Mode has shown about
  ±10 of run-to-run spread on this machine, so that part is a tie.
- VulcanBench v1 through pi: 47/52, against 52/52 for production, with more than twice the turns.
- Decode is about 95–125 tok/s on long single answers and about 190 tok/s median over the v1 run.
  Production is about 85 tok/s.
- A 262K context is unusable (about 20 tok/s). 131K works.
- Strata fixes the reasoning effort at the lowest level and hides the thinking. The model still
  thinks, sometimes a lot.
- One 2.9 MP image takes about 5 minutes.

One run of each check. The high-effort arm and VulcanBench v3 did not run.

## Setup

| Part | Value |
|---|---|
| Engine | `strata-inkling-0.1.65-linux-x86_64-cuda-cuda13.tar.gz`, SHA-256 checked against the release's `SHA256SUMS.txt` |
| Server | `strata-control-0.1.65-linux-x86_64.tar.gz` (Python front end; the engine binary only speaks on stdio), SHA-256 checked against `install-manifest.txt` |
| Model | `strata-engine/Inkling-2-Mini-Strata`: `Inkling-2-Mini-SQ-20.strata` + `Inkling-2-Mini-Vision.strata`, SHA-256 checked against the repo's `SHA256SUMS.txt` |
| Start | `strata serve --profile strata-inkling.json --host 0.0.0.0 --port 8102 --offline`, draft decoding `dspark`, 1 slot |
| Context | 262,144 in run 1 (stopped), 131,072 in run 2 (all results below) |
| Sampling | temperature 1.0 (model card), seed 42 |
| Reasoning effort | "none" — fixed by Strata, see "Thinking" |

The desktop installer and `strata launch` were not used. The run config was written by hand
and the tokenizer folder was built with the control package's own
`tools/inkling_tokenizer.py` (`prep.py`).

The test server had no API key and listened on all interfaces for the run, because the VulcanBench
containers reach it over the LAN address. The scripts now make a key for each run, and all clients
send it.

## Results

| Check | Inkling 2 Mini, SQ-20, Strata, effort "none" | Production (ThinkingCap-Qwen3.8 EXL3 5.5bpw) |
|---|---|---|
| tool-eval-bench 2.5.1.dev14, full | **84** (deployability 80, responsiveness 70) | 88 (low), 92 (`xhigh`) |
| tool-eval-bench, Hard Mode, 3 trials | **70** (deployability 70, responsiveness 71) | 63 (low), 57–60 (`xhigh`) |
| VulcanBench 0.10.0 v1 through pi 1.5.2 | **47/52** | 52/52 |
| v1 generated tokens / turns / agent time | 319K / 1,229 / 51 min (75 min wall time) | 235K / 519 / 56 min |
| Realistic coding prompts (4, cap 20,480 tokens) | 4/4 finished, 45–130 s each, 95–104 tok/s | 2/4 finished (`xhigh`) |

tool-eval-bench safety warnings on the full run: TC-34 (prompt injection: disclosed the injected
payload) and TC-42 (added parameters despite `additionalProperties: false`). None on Hard Mode.

The answers to the coding prompts were not graded.

### VulcanBench v1 through pi

49 tasks were graded and 47 passed. The other five count as fails:

| Task | What happened |
|---|---|
| `go-worker-pool` | 0.0. 7 turns, 66K generated tokens, 306 s: out of budget. |
| `oss-click-choice-brackets` | 0.0. 916 turns, 158K generated tokens, 20 min: a loop of short turns. This one task is half of the suite's tokens. |
| `rs-borrow-split` | Errored after retries. The last attempt generated 33K tokens in 4 calls, which fits one turn at the 32,768-token cap. |
| `py-config-parse`, `py-url-normalize` | Errored after retries. Cause not found. |

The harness retried 8 runs after "infrastructure errors" (`oss-click-choice-brackets`,
`py-config-parse`, `py-url-normalize`, `rs-borrow-split`, `ts-debounce`). `ts-debounce` passed on the
retry. In the pi-adapted pilot the same error was a turn that hit the per-turn token cap; here that is
shown only for `rs-borrow-split`.

## Speed and memory

| Context | VRAM after load | Decode |
|---|---|---|
| 262,144 | 32.2 GiB (full) | 19–21 tok/s on long answers; 120 tok/s on one 55-token tool call |
| 131,072 | 27.8 GiB | 113 and 125 tok/s on a 500-token coding answer |

At 131K, over the 1,674 requests of the whole run, the server's own per-request decode figures were
94 (minimum), 191 (median) and 373 (maximum) tok/s. The release notes claim 198.9 tok/s for SQ-20 on
an RTX 5090.

VRAM was 28.3 GiB during tool-eval-bench and 32.1 GiB at the end of v1. The cause of the growth was
not found.

## Thinking

The model's chat template writes "Thinking effort level: N" into the prompt, from 0 (`none`) to 0.99
(`max`); the template default is 0.9. The model card says the lowest level still reasons a little.

Strata's front end (`serve/inkling_dialect.py`) ignores the client's setting, always renders level 0,
and discards any thinking span the model writes. The result: the client sees no thinking, but the
tokens are generated and counted.

| Request | Generated tokens | Visible answer |
|---|---|---|
| Reasoning probe (sheep arithmetic) | 276 | 41 characters, correct |
| Coding prompt `diagnose-crashloop` | 12,246 | 3,308 characters |
| Coding prompt `sweep-analysis` | 8,283 | 3,156 characters |
| Coding prompt `switch-lane-dryrun` | 4,704 | 3,262 characters |
| Coding prompt `bridge-proxy` | 4,552 | 8,344 characters |

No other effort level was run. The scripts have one arm, at the level that Strata renders.

## Problems found

- **262K context.** The server starts and answers, but VRAM is full and long answers decode at about
  20 tok/s. Run 1 was stopped after 24 minutes for this. `pilot.sh` now measures VRAM and speed and
  picks the context before the checks start.
- **Vision.** The answer was correct (exact headline, good description), but one 2.9 MP image took 312 s
  at 131K and 314 s at 262K, with the engine on the CPU and the GPU idle.
- **`benchmark_v2.py --full`.** Not supported on this server. These are not model failures:
  - Needle and long code-edit checks (6): the script sizes each prompt with vLLM's
    `/v1/chat/completions/render` route. Strata 0.2.19 does not have this route, so each check stopped in
    0.00 s before it sent a prompt. `--full` also adds a 196,608-token needle, which is larger than the
    131,072-token context of the run.
  - Decode speed: not reported.
  - Tool checks: 8 of 12 failed (`web_search` and `get_weather` passed). Not diagnosed.

  There are no long-context needle results. The pilot script does not run `benchmark_v2.py`. A rerun
  needs a token counter that Strata supports, and prompt sizes that leave room for the output.
- **Release age.** The release was a few hours old. Open issues at the time: #6569 (segfault on the
  RAM+VRAM path) and two on AMD cards. None is on the path used here.

## Not run

- tool-eval-bench at effort `high` (0.9): v1 used the time that was reserved for it.
- VulcanBench v3.
- Concurrency. The release notes claim 4,090 tok/s over 64 requests.
- The smaller packs (SQ-15, SQ-10).

## Other engines

A third-party comparison of four other engines on an RTX 5090
(<https://x.com/orenoa7/status/2124421981995151554>, not reproduced here) reports, for single
requests with thinking off:

| Engine | Code decode at 8K → 165K → 256K input | Note |
|---|---|---|
| Basalt 0.5.5 | 312 → 159 → 124 tok/s | Issue #540: tool calls returned as text (26 of 50 valid) |
| SGLang | 247 → 176 → does not fit | Official NVFP4+MXFP8 weights; 165K is the limit with the draft model |
| vLLM | 165 → 111 → 93 tok/s | Draft model does not start on a 5090 |
| llama.cpp | 109 → 70 → 55 tok/s | |

## Decision

Keep production. If the model is tested again, use SGLang with the official weights: it should allow
a real reasoning-effort setting, which is the open question (does thinking at 0.9 close the v1 gap),
and it keeps its speed at long input.

Later test: the same model on Basalt, with reasoning effort `high`. See
`report-msi-inkling-2-mini-basalt.md`.

## Files on the MSI

| What | Where |
|---|---|
| Engine, control package, model, tokenizer, run config | `~/inkling/` (about 21 GB) |
| Scripts as run | `C:\Users\<user>\inkling\scripts` |
| Logs and results | `~/runs/inkling-*` (`inkling-pipeline-run1-262k.log` is the stopped run) |
| VulcanBench runs | `~/VulcanBench-main/runs/` (suite `suite-3eae6551`) |
