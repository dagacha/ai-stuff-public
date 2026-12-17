# MSI RTX 5090: Qwen3.8-27B pi-adapted (harness-hub LoRA)

**Status:** NOT production. The arm `pi-55-mtp-262k-vision` was promoted on 2026-11-20 at
10:09 GMT. The owner asked for the rollback that evening, after about 8 hours.
ThinkingCap-Qwen3.8-27B is the production model again, and it is the default arm of the repo
launcher. Promote again: `bash configs/msi/pi-adapted-exl3/promote.sh`. Roll back:
`bash configs/msi/pi-adapted-exl3/promote.sh rollback`. The default in the checkout and the model
that runs can be different: `curl -s http://<bridge>:8100/v1/models` shows the model that runs.
The text below is the record of the promotion.

**Dates:** 2026-11-18 to 2026-11-20. **Hardware:** MSI, RTX 5090 32 GB, WSL2.

## Summary

`harness-hub/Qwen3.8-27B-pi-adapted` is an Apache-2.0 LoRA (r=32) on `Qwen/Qwen3.8-27B`. Hugging Face
trained it with reinforcement learning inside the pi coding agent, with thinking off. The model card
says: with thinking off, the adapter is as accurate as the base model at `xhigh` thinking, with about
4.5 times fewer tokens.

We tested that claim on this machine. Through pi, the adapter gives the same VulcanBench scores as the
production model (ThinkingCap at `xhigh`) with about one third of the tokens and less than half the
time. Without pi, tool-eval-bench shows a small loss. Production is used almost only through pi, so
the adapter was promoted on 2026-11-20. It was rolled back the same evening (see Status).

## Results through pi (VulcanBench 0.10.0, pi 1.5.2, one run each)

| Model | Engine | v1 pass | v1 tokens | v1 time | v3 pass | v3 tokens | v3 time |
|---|---|---|---|---|---|---|---|
| **pi-adapted, EXL3 5.5bpw, thinking off (production for 8 hours on 2026-11-20)** | exllamav3 + MTP | **52/52** | 73K | 27 min | **20/23** | 241K | 105 min |
| ThinkingCap-Qwen3.8 EXL3 5.5bpw, `xhigh` (production before and after) | exllamav3 + MTP | 52/52 | 235K | 56 min | 20/23 | 758K | 271 min |
| pi-adapted, UD-Q6_K + LoRA, thinking off | llama.cpp, no MTP | 51/52 | ~75K | ~59 min | 20/23 | 228K + pennylane | 134 min + pennylane |
| base Qwen3.8 UD-Q6_K, `xhigh` | llama.cpp, no MTP | 51/52 | ~345K | ~147 min | not run | | |
| base Qwen3.8 UD-Q6_K, thinking off | llama.cpp, no MTP | 46/52 | ~245K | ~119 min | not run | | |

Tokens are generated tokens. Time is agent time. The llama.cpp rows for v1 include a second run of the
tasks that an `npx` hang stopped (see "Harness notes"); their token and time values are approximate.

v3 tasks that did not pass:

- pi-adapted EXL3: `sqlglot-canonicalize-internal-names` (0.17), `pennylane-trotter-fragmented` (0.40),
  `aiohttp-upgrade-deferred` (0, a test script written by the model did not return and used the 45-minute
  budget).
- ThinkingCap: `sqlglot-canonicalize-internal-names` (0.17), `flask-teardown-robust` (0.67),
  `pennylane-trotter-fragmented` (0, 60-minute budget used).
- pi-adapted llama.cpp: `sqlglot-canonicalize-internal-names` (0.17), `networkx-leiden-communities`
  (0.83), `pennylane-trotter-fragmented` (three attempts, each stopped at the 16,384-token turn limit).

A difference of one or two tasks between single runs is not significant.

## Results without pi (tool-eval-bench 2.5.1.dev14, seed 42, full / Hard Mode x3)

| Arm | Full | Hard Mode | Safety warnings |
|---|---|---|---|
| pi-adapted EXL3 5.5bpw, thinking off | 80 | 53 | TC-34, TC-35 |
| pi-adapted UD-Q6_K + LoRA, thinking off | 81 | 60 | TC-34, TC-35 |
| pi-adapted UD-Q6_K + LoRA, thinking off, card sampler (0.8 / top-p 1.0) | 78 | 67 | TC-34, TC-35 |
| base UD-Q6_K, `xhigh` | 87 | 60 | TC-34 |
| base UD-Q6_K, thinking off | 83 | 67 | TC-34 |
| ThinkingCap EXL3 (earlier runs): `low` / `xhigh` | 88 / 92 | 63 / 57-60 | TC-35 at `low` |

The adapter is trained for the pi tools. With other tools it is a little worse than its base model.
Hard Mode results change by about 10 points between runs. The llama.cpp arms lost four requests in
each full run to a grammar-parse error in the August build; all four arms had the same loss.

## Gates on the production checkpoint

- Load: 26.3 GiB with the 262K NVFP4 cache, MTP head, and vision tower. Peak in the runs: 29.3 GiB.
- Speed: median decode 200.5 tok/s (benchmark_v2). Four realistic coding prompts with thinking off:
  4/4 complete, 9 to 23 s each, 93 to 158 tok/s.
- Long context: needles pass at 8K, 65K, 131K, and 196K. Deterministic tool calls: 12/12.
- Vision: 28 MP image x3 and the multi-image check pass.

## How the checkpoint was built

Two scripts in `configs/msi/pi-adapted-exl3/exl3/` do these steps. Start them in this order; the
commands are in `configs/msi/pi-adapted-exl3/README.md`.

1. `download-bf16.sh`: download `Qwen/Qwen3.8-27B` (BF16, revision `3756181`) and the adapter
   (revision `78eacec`). `pipeline.sh` does not download. It waits for the end of this script.
2. `pipeline.sh`: merge on the CPU, one shard at a time (`merge.py`). The adapter has 256 LoRA pairs, all in the
   language model: the MLP of all 64 layers and the attention of 16 layers.
3. `pipeline.sh`: convert to EXL3 5.5bpw with the ThinkingCap recipe (bits 5.5, head 6, mtp 4,
   vision bf16, mul1, calibration 250 x 2048) and the converter
   `configs/msi/thinkingcap38-exl3/convert.py`. The conversion took 77 minutes.

The pipeline now writes to a candidate directory and refuses to write to the checkpoint that
production serves, or that a rollback arm serves. `exl3/install-candidate.sh` moves a good
candidate to the production path and puts the old checkpoint back if the promotion fails.
The build of 2026-11-19 wrote directly to the production path; no production server used that path
at that time.

The LoRA update is small: about 0.1 to 0.2 percent of the weight norm. `merge.py` measures the
relative error of the applied update after a merge into BF16: the norm of (applied update minus
intended update), divided by the norm of the intended update. The value is about 0.64. This is the
size of the rounding error. It is not the part of the update norm that is lost; that value was not
measured. `merge.py --dtype f32` writes the merged tensors as float32. The
exllamav3 loader reads them as float16, which keeps more of the update. The v1 result through pi (301
turns, 73K tokens) is the same as for the adapter on llama.cpp without quantization of the update
(about 320 turns, 75K tokens). This shows that the adapter behavior stayed after quantization.

## Serving changes

- New arm `configs/msi/qwen38-exl3-canary/pi-55-mtp-262k-vision.env`. It sets the served names and
  `DEFAULT_THINKING=off`.
- `configs/msi/serve-qwen38-exl3.sh` reads `SERVED_NAMES` and `DEFAULT_THINKING` from the arm.
  Arms without these variables are not changed. Its default arm is ThinkingCap again (it was the
  new arm during the promotion). `promote.sh` installs it with the default arm changed to the new
  arm.
- The unit runs the launcher at `/mnt/c/Users/<user>/scripts/serve-qwen38-exl3.sh` (the scripts
  moved there on 2026-10-19). `configs/msi/qwen38-exl3.service` now has this path. `promote.sh`
  reads the path from the live unit and stops if it is different.
- The deployment-kit patch adds `--default_thinking {on,off}` to `serve_openai.py`. The default is
  `on`. With `off`, a request that does not mention thinking runs without it. A request with
  `enable_thinking: true`, `thinking.type: enabled`, or a reasoning effort still runs with thinking.
  A `thinking.type` that the server does not know (for example `auto`) is ignored: it does not stop
  an effort from turning thinking on. Only a known effort or alias turns thinking on: an empty or
  unknown effort keeps the default. These two rules were added after the promotion (review of
  PR #147). They are in the kit file and in the patch; a server gets them when it starts.
  Test: `configs/msi/pi-adapted-exl3/test-kit-thinking.py`.
- The name `thinkingcap-qwen3.8-27b-exl3-5.5bpw` is not served by this arm. The other aliases stay.
- pi clients, only while this arm is promoted: set the model to
  `qwen3.8-27b-pi-adapted-exl3-5.5bpw` and the thinking level to `off`. First make sure that
  `/v1/models` lists this id: the server answers a model id that it does not list. After the
  rollback, clients use `thinkingcap-qwen3.8-27b-exl3-5.5bpw` again.

## Harness notes

- VulcanBench 0.10.0 has a pi harness for macOS only. `patch-vulcanbench-pi.py` is a local port: pi
  runs in a Docker container made from the sandbox image of each task (`--agent-container`). The
  agent container has network access, because pi must reach the model server.
- The first runs had no `NPM_CONFIG_OFFLINE`. Some TypeScript tasks stopped in `npx` until the time
  budget ended. The tasks with this hang were run again with the fix. Tasks that used their budget for
  other reasons stay as failures.
- The llama.cpp rows come from one run of `run-pi-vulcan.sh` with
  `PLAN="lora:v1 base-xhigh:v1 base-nothink:v1 lora:v3 base-xhigh:v3 base-nothink:v3"` and a start
  limit at 06:30 GMT. `lora:v3` was the last item that started. The default `PLAN` of the script is
  now the four items that ran. Reruns that replace the first
  attempt in the table: pi-adapted `ts-deep-merge`, `ts-event-emitter`; base `xhigh`
  `ts-deep-merge`, `ts-event-emitter`, `ts-debounce`; base thinking off `ts-debounce`,
  `ts-schema-validate`, `ts-retry-backoff` (this one failed again). `vstatus.py` shows raw attempt
  counts and does not make this replacement.
- The ThinkingCap row comes from `run-pi-prod.sh` when ThinkingCap was the live model
  (`M=thinkingcap-qwen3.8-27b-exl3-5.5bpw THINK=xhigh EFFORT=extra-high`). The script now uses the
  pi-adapted model by default and stops if the server does not list the model id.
- The first version of the port put the API key value in the `docker run` arguments, and the trace
  records these arguments. All runs used the placeholder key `local`. The port now gives docker the
  variable name only.
- pi reports reasoning tokens as 0. Thinking tokens are in the generated-token count.
- A turn that reaches the token limit of the model entry makes pi stop with `length`. VulcanBench
  records this as an infrastructure error and tries again. The llama.cpp arms had a 16,384-token limit;
  the EXL3 arms had 32,768.
- The scores of the old harness loop (ThinkingCap 16/23 on v3) are not comparable with these runs.

## Known limits

- Each result is one run on a small suite.
- The base model was not run on v3 through pi. We cannot say how much of the v3 result comes from
  the adapter and how much from pi.
- With thinking off, the model sometimes writes long visible reasoning and sometimes starts test
  scripts that do not return. The pi shell tool has no default timeout.
- Use without pi is a step down from ThinkingCap (tool-eval-bench 80 against 88 to 92).
- tool-eval-bench 3.0.0 and a new VulcanBench baseline for the other lanes are not done.
