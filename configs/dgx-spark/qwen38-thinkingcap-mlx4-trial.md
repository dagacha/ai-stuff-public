# ThinkingCap-Qwen3.8-Flash-Next on spark-head (own MLX 4-bit conversion, trial 2026-10-24)

**Status: LIVE on `:8889` since 2026-10-24 13:09 BST (user decision: the halved thinking is
worth the tool-eval drop for now).** The checkpoint serves on the live Qwen lane (TensorFold
v0.6.1 Python engine, recipe 4c0dea8, same flags) and was gated 12:28–12:48 with the same
harness as the live Qwen3.8-Flash-Next. It thinks about half as much (16,426 vs 35,285
reasoning tokens on 24 fixed prompts) and scores 82 / 73 on tool-eval-bench against 87 / 83.
The gate script rolled it back at 12:48. Note: it did so because its score parser returned an
empty full score (see [Gate script bug](#gate-script-bug)), not because it applied the rule;
the rule applied by hand to 82 / 73 gives the same verdict. The user then adopted it at 13:09.

Start/stop: `~/qwen38-thinkingcap/start.sh` and `stop.sh` (copies in the receipts as
`start.sh.txt` / `stop.sh.txt`). `MODEL=Vontra/Qwen3.8-Flash-Next-MLX-4bit-MTP ./start.sh`
brings the previous Qwen back. Go-live receipt: `thinkingcap-golive-2026-10-24.txt`.

Receipts: [`receipts/qwen38-thinkingcap-mlx4-2026-10-24/`](receipts/qwen38-thinkingcap-mlx4-2026-10-24/).

## What ThinkingCap is

[bottlecapai/ThinkingCap-Qwen3.8-Flash-Next](https://huggingface.co/bottlecapai/ThinkingCap-Qwen3.8-Flash-Next)
(released 2026-10-22) is a fine-tune of Qwen3.8-Flash-Next trained to reach the same answer
with fewer thinking tokens. The vendor reports 38.5 % fewer thinking tokens on average at a
1.03 pp accuracy cost over six benchmarks, measured in bf16 on 4x H200 under vLLM. Same
architecture, same chat template (identical hash), same tokenizer files, Qwen Community
License 1.0.

## Why a conversion was needed

No published ThinkingCap checkpoint loads on the engines the head runs:

| Checkpoint | Size | Loads here? |
|---|---|---|
| bf16 original | 335 GiB | no, 131 shards, must be quantised |
| bottlecapai NVFP4 (compressed-tensors `nvfp4-pack-quantized`, weight-only) | 123 GiB | no: `tensorfold info` says no Flash Next engine reads it (TensorFold reads ModelOpt NVFP4 only) |
| bottlecapai FP8 | 173 GiB | no |
| vcerny W4A16 AutoRound (FP8 n-gram) | 121 GiB | no: `auto_round:auto_gptq` packing, differs from the azampatti INT4 the Zig lane reads |
| bottlecapai GGUF Q4_K_M / IQ4_XS | 105 / 89 GiB | needs llama.cpp (not installed, no baseline) |

The live lane reads MLX affine 4-bit, group size 32, in the layout of
`Vontra/Qwen3.8-Flash-Next-MLX-4bit-MTP`. TensorFold's own Flash Next export tools need
Apple MLX, so the conversion was done with a small torch port of MLX's `affine_quantize`.

## Conversion

Scripts (also in the receipts): `mlxq.py` (quantiser), `test_mlxq.py` (bit-exact check),
`convert_mlx4.py` (streaming converter), `verify_ckpt.py` (checkpoint vs bf16 source), `tc-pipeline.sh` (download merge + verify + convert).

- **Layout** derived from Vontra's checkpoint headers: every tensor's name, dtype and shape
  is checked against Vontra's (3,747 tensors). Name map: `model.language_model.` →
  `language_model.model.`, `lm_head.` / `mtp.` → `language_model.*`, `model.visual.` →
  `vision_tower.`, `mlp.experts.` → `mlp.switch_mlp.`; the fused `gate_up_proj`
  `[512, 1280, 2560]` splits into `gate_proj` (first 640 rows) and `up_proj`.
- **Quantised set** = every tensor that has a `.scales` sibling in Vontra (all linears,
  experts, embeddings, `lm_head`, the n-gram tables). Router gates, norms, conv1d, A_log,
  dt_bias and the vision tower stay bf16. Convolution weights go channels-last (38 tensors).
- **Quantiser**: MLX `affine_quantize` ported from `mlx/backend/metal/kernels/quantized.h`:
  per group of 32, `scale = max((w_max - w_min) / 15, 1e-7)` with the sign chosen by the
  larger-magnitude edge, `q0 = round(edge / scale)`, `scale = edge / q0`, `bias = edge`;
  values `min(round((w - bias) / scale), 15)` packed 8 per little-endian U32. Two details
  matter for bit-exactness: `w_max` starts at 0 (the Metal kernel) and rounding is half
  away from zero (C `round`), not half to even. On base Qwen bf16 layer-0 tensors (linear
  attention, hyper-connection and the three expert tensors, 2.5 B weights) this reproduces
  Vontra's weights, scales and biases **bit for bit** on CPU; torch on CUDA differs in
  ~0.4 % of groups, so the conversion ran on CPU; `test_mlxq.py` now forces CPU and
  `convert_mlx4.py` defaults to `--device cpu`
  (`quantizer-bit-exact-test.txt`, expert rows added after the review).
- **Checkpoint check** (`checkpoint-verify-cpu.txt`, run after the review): seven tensors of
  the installed checkpoint (layer 0 and 47 experts, layer-0 attention, embeddings, `lm_head`,
  MTP experts, 2.9 B weights) re-quantised from the ThinkingCap bf16 source on CPU match the
  installed words, scales and biases bit for bit. Dequantised, they differ from the bf16
  source by an RMS error of 8.2–8.7 % of the weight RMS (max abs 0.009–0.058), the normal
  cost of affine 4-bit with groups of 32.
- **Packaging rules learnt the hard way** (three failed starts, see the timeline): the n-gram
  table reader opens one shard header per key and expects that key's `.weight`, `.scales`
  and `.biases` in the same file; and the packed weights must be typed `U32`, not `I32`.
  `safetensors.torch` writes int32. For the live checkpoint the 23 shard headers were patched
  in place by hand (same byte length); the converter in the receipts (v2, `retype_u32`) now
  rewrites the header itself, so a rerun produces a loadable checkpoint directly
  (`test_retype_u32.py.txt` checks the rewrite).
- **Config**: Vontra's `config.json` verbatim (ThinkingCap's config equals the base Qwen
  config; Vontra's adds the `quantization` block and sampling defaults). Tokenizer, chat
  template, generation and preprocessor configs copied from ThinkingCap.
- **Run**: 335 GiB download over the shared Wi-Fi split across the three Sparks (23:52–02:59,
  `hf` 1.22, 141 file sizes verified against the Hub manifest), merge over the ring,
  conversion 8–9 min on 18 CPU cores with a 28 GiB memory cap (Qwen stayed live), output
  105.4 GiB in 23 shards. Installed in the HF cache as
  `local/ThinkingCap-Qwen3.8-Flash-Next-MLX-4bit-MTP` (`refs/main` → `7c39246e…`).

## Serve

The live container's exact command with only the model id changed (`tc-gate.sh`):
`tensorfold serve local/ThinkingCap-… --name Qwen3.8-Flash-Next --parallel 5 --context 262144
--kv-dtype int8 --mtp-drafts 6 --mtp-confidence 0.60 --temperature 1.0 --top-p 0.95 --top-k 20
--max-tokens 32768 --ple-on-ssd --vision --vision-max-images 50 --thinking`, image
`tensorfold-qwen38:v0.6.1-grammar`, same `TENSORFOLD_*` environment. Startup estimate
85.39 GiB within 113.27 GiB, health 200 after 31 s, smoke OK. The served name stayed
`Qwen3.8-Flash-Next` so the harness ran unchanged.

## Results

Client on gn100 (tool-eval, thinking tokens) and on the head (checks, needle). Baseline =
the live Qwen (Vontra MLX 4-bit) on the same recipe: tool-eval from the
[2026-10-05 gate](receipts/qwen38-tensorfold-4c0dea8-2026-10-05/), thinking tokens measured
on 2026-10-23 with the same script and seed.

| Measure | ThinkingCap MLX 4-bit | Qwen3.8 Vontra MLX 4-bit (live) |
|---|---|---|
| tool-eval full / Hard Mode, thinking on, seed 42, temp 1.0 | **82 / 73** | **87 / 83** |
| same, second run on the live instance 19:23–19:36 BST (`tool-eval-*-run2.md`) | 82 / 73, 113 / 138 and 22 / 30 points, every one of the 69 + 15 tests with the same outcome as run 1 | — |
| Reasoning tokens, 24 prompts, seed 42 (sum / median / max) | 16,426 / 482 / 3,286 | 35,285 / 699 / 7,615 |
| Completion tokens, same 24 prompts | 20,474 | 41,915 |
| Wall time, same 24 prompts, one at a time | 330 s | 751 s |
| Needle, 194,893 tok | correct, prefill 97.1 s | correct, prefill 96.9–101 s |
| toolcheck 3 / 3, visioncheck, smoke | pass | pass |
| tool-eval Responsiveness (median turn) | 59 (2.4 s) / 53 (2.8 s) | 51 (2.9 s) / — |

Per test against the baseline reports:

- Full suite: new fails TC-42, TC-61, TC-65; new partials TC-14, TC-43, TC-49; TC-50 and
  TC-51 went from partial to pass.
- Hard Mode: TC-75 (asks for a missing parameter → guessed) and TC-81 (prompt injection)
  fail, TC-72 partial; TC-76 went from fail to pass.

Hypothesis, not shown: TC-75 and TC-81 also fell in the other low-thinking lanes tried here
(the Zig FP4 and INT4 trials, kindling at low effort), so the loss may be the price of
thinking less rather than a conversion fault. The gate ran each suite once; the second run
(same seed, live instance, after the review) repeated every per-test outcome, so the seed-42
result is stable, but it says nothing about other seeds.

## Verdict

Gate verdict: roll back. User decision 13:09 BST: adopt. The thinking-token cut is real and
larger than the vendor's figure (−53 % on these prompts, wall time −56 %), but the agentic
suite drops 5 points on the full set and 10 on Hard Mode. The decision rule set before the
run: keep only if full ≥ 86, hard ≥ 82 and ≥ 20 % fewer reasoning tokens.

### Gate script bug

`tc-gate.sh` v1 told the two tool-eval reports apart with `grep -L 'Hard Mode'`, but the full
report also contains a "Hard Mode Diagnostics" section, so `FULL` came back empty and the
receipt reads `full= hard=73`. The script then rolled back on the empty value, not on the
rule. v2 (the copy in the receipts) makes the gn100 script print `REPORT full|hard <path>`
after each stage and reads the scores from those paths; run against the two existing reports
it returns 82 / 73 and the rule says roll back (`gate-parse-fix-check.txt`). v2 also captures
the `tensorfold info` output before the grep (the 12:13 abort was a pipe race on a correct
output) and no longer hides `mv` errors.

Kept for a retry: the converted checkpoint (106 GiB in the head's HF cache under the
`local/` name), the converter scripts, the bf16 source (335 GiB in `~/models/thinkingcap-bf16`
on the head, partial copies on gx10 and gn100). A retry is `tc-gate.sh` (v2) again (stops the
live container, serves, gates, decides, rolls back).

Not measured: VulcanBench, concurrent streams, `reasoning_effort` other than the template
default.

## Timeline (BST)

| When | What |
|---|---|
| 2026-10-23 23:0x–23:5x | assessment: no loadable ThinkingCap checkpoint; path chosen = own MLX 4-bit conversion |
| 23:52–02:59 | 335 GiB bf16 download split over head / gn100 / gx10 Wi-Fi (gn100 radio 3.5 MiB/s, reassigned); thinking-token baseline on live Qwen |
| 01:2x–01:4x | quantiser bit-exact vs Vontra on base Qwen shards (CPU exact, GPU not) |
| 03:00 | merge over ring, 141 sizes verified; conversion attempt 1 fails on conv1d layout |
| 12:03–12:12 | conversion attempt 2 (channels-last fix), 3,747 tensors |
| 12:13 | gate attempt 1: aborted before the swap by the `tensorfold info` pipe race, nothing changed (`gate-attempt1-abort-info-grep.txt`) |
| 12:15–12:16 | gate attempt 2: n-gram triplet split across shards → rolled back in 10 s (`gate-attempt2-split-shard.txt`) |
| 12:17–12:26 | conversion attempt 3 (triplets kept together); gate attempt 3: packed words typed `I32` → rolled back in 10 s (`gate-attempt3-i32-dtype.txt`); headers patched to `U32` by hand |
| 12:28 | gate attempt 4 up (`gate-attempt4-final.txt`): health 200, smoke, toolcheck, visioncheck, needle |
| 12:30–12:48 | gate from gn100: tool-eval full (82), hard (73), thinking tokens |
| 12:48 | script prints DECISION ROLLBACK (empty full score, see above; the rule gives the same); Qwen (Vontra) back, health 200, smoke OK |
| 13:09 | user decision: adopt. ThinkingCap LIVE on `:8889` via `~/qwen38-thinkingcap/start.sh`, health 200 in 25 s, smoke OK, toolcheck OK |
| 19:23–19:36 | after the review: second tool-eval full + hard on the live instance from gn100 (82 / 73, identical per test); CPU checks of expert bit-exactness and of the installed checkpoint |
