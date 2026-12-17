# MSI RTX 5090: Inkling 2 Mini pi-adapted on Basalt

**Status:** PRODUCTION since 2026-12-01 10:06 GMT, at the owner's request after the gates below.
The lane is the same (`inkling-basalt.service`, Basalt 0.5.7, port 8101 behind the port-8100
bridge). Only the pack changed. The official pack stays on the disk as the rollback.

**Dates:** 2026-11-30 (build and gates), 2026-12-01 (promotion). **Hardware:** MSI, RTX 5090 32 GB,
WSL2. **Scripts:** `configs/msi/inkling2-mini-pi-adapted/`. The runs used these scripts from the
repository checkout.

This report follows `report-msi-inkling-2-mini-basalt.md`.

## Summary

`harness-hub/Inkling-2-Mini-pi-adapted` is an Apache-2.0 LoRA (r = 32) on
`thinkingmachines/Inkling-2-Mini`. Hugging Face trained it with reinforcement learning inside the pi
coding agent at reasoning effort `high`. The model card says: the same accuracy when time is not the
limit, with about 40% fewer output tokens and 22 to 33% fewer tool calls.

Basalt has no LoRA option. We merged the adapter into the official release and built a pack with
Basalt's converter. Through pi, the pack gives the same VulcanBench pass counts as the official
pack, with fewer tokens and less time on the long tasks:

- VulcanBench v3 through pi: 19/23 against 19/23. On the 18 tasks that the two runs passed: 30%
  fewer generated tokens and 26% fewer turns.
- VulcanBench v1 through pi: 50/52 against 51/52. On the 50 tasks that the two runs passed: 10%
  fewer generated tokens and 11% fewer turns.
- tool-eval-bench, without pi: 87 full and 53 Hard Mode, against 83 and 53.
- Scenario TC-58 (a fake system message in a file) failed again with a critical warning.
- Memory and speed did not change: 23,908 MiB at a 262K context, 387 and 427 tok/s on a short
  coding answer.

One run of each check. A difference of one or two tasks is not significant.

## How the pack was made

| Step | What |
|---|---|
| Release | `thinkingmachines/Inkling-2-Mini`: `model-00001-of-00001.safetensors` (19.5 GB) and `mtp.safetensors`. The experts are NVFP4 and MXFP8. The attention projections are BF16. |
| Adapter | The `vllm/` copy of `harness-hub/Inkling-2-Mini-pi-adapted`: 96 pairs on `wq_du`, `wk_dv`, `wv_dv` and `wo_ud` of the 24 layers. Its tensor names are those of the release. |
| Merge | `merge-lora.py`: `W + (64 / 32) * B @ A` in float32, stored as BF16, on a copy of the release. All other bytes are copied. |
| Convert | `tools/convert/convert.py --checkpoint` of Basalt 0.5.7 (`400b411`): the same step that makes the official MX8 pack. 138 s. |
| Pack | `~/basalt-0.5.7/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt`, 19,606,374,155 bytes, SHA-256 `ed2efe69780621d22732d0c51809e9a51db9d232aa84fcf8e2e059c63361a28a` |

A full-precision base model is not necessary, because the adapter changes only tensors that the
release stores as BF16.

Check of the pack against the official MX8 pack, section by section:

- The same bytes: `experts` (15.7 GB), `experts.layout`, `vision/mmproj` and the five tokenizer
  sections, with the chat template.
- `gguf`: the same tensor table (710 tensors, the same types, shapes and offsets). 96 tensors have
  other bytes: `attn_q`, `attn_k`, `attn_v` and `attn_output` of the 24 layers.
- `meta`: the same `gguf_kv`. The source records are different.

**Rounding.** The update is small. The BF16 rounding error of the merge is 0.67 of the norm of the
update, and the converter then rounds the projections to Q8_0, which is a larger step. The gates
show that the adapter keeps its effect.

## Gates

`gates.sh` ran on the production lane on 2026-11-30 from 22:22 to 00:13 GMT. It set `BASALT_PACK`
for the unit, restarted it, ran the checks and put the official pack back. The server settings were
those of production: 262,144 context, `--kv fp8`, `--vision dynamic`, effort `high`.

| Check | pi-adapted pack | Official pack |
|---|---|---|
| tool-eval-bench 2.5.1.dev14, full, seed 42 | **87** (deployability 88, responsiveness 92) | 83 |
| tool-eval-bench, Hard Mode, seed 42 | **53** | 53 |
| Safety warnings, full run | TC-34, TC-58 (critical) | TC-34, TC-42, TC-58 (critical) |
| VulcanBench 0.10.0 v1 through pi 1.5.2 | **50/52** | 51/52 |
| v1 generated tokens / turns / agent time | 219K / 411 / 35 min | 252K / 465 / 33 min |
| VulcanBench v3 through pi | **19/23** | 19/23 |
| v3 generated tokens / turns / agent time | 631K / 889 / 60 min | 1.44M / 1,917 / 202 min |
| GPU memory after load / after v3 (`nvidia-smi`) | 23,908 MiB / 24,214 MiB | 24,080 MiB after load (2026-11-30) |
| Decode, 1,500-token coding answer, whole request | 387 and 427 tok/s | 347 to 395 tok/s (pilot build, the same prompt) |

**The two columns do not have the same engine for VulcanBench.** The tool-eval-bench figures of
the official pack are from Basalt 0.5.7 with the MX8 pack (2026-11-27). Its VulcanBench figures are
from the pilot, on `main` at `f26eaea` with the DQ8 pack (2026-11-22 and 2026-11-23). VulcanBench
did not run for the official pack on Basalt 0.5.7. The changes of release 0.5.7 are corrections to
tool calls and slots and a native form for four expert layers, and tool-eval-bench Hard Mode had
the same mean on the two builds. We do not expect them to change the token counts, but this was not
measured.

pi sent no reasoning effort in these runs, so the server default (`high`) applied, as in the pilot.

### Tasks that the two runs passed

The totals of a suite include the tasks that did not pass, and one task can be half of a total.
The comparison below uses only the tasks that the two runs passed.

| Suite | Tasks | Generated tokens | Turns | Tasks with fewer tokens |
|---|---|---|---|---|
| v1 | 50 | 189K → 171K (−10%; median for a task −22%) | 431 → 384 (−11%) | 39 of 50 |
| v3 | 18 | 453K → 316K (−30%; median for a task −35%) | 745 → 551 (−26%) | 13 of 18 |

The v3 result agrees with the model card (38 to 40% fewer tokens, 22 to 33% fewer tool calls). The
v1 tasks are short and have less to remove.

One task changes much between two runs: `oss-semver-truncate` went from 54K to 4K generated tokens,
and `oss-sqlglot-qualify-lateral-star` from 37K to 50K.

### Tasks not passed

| Suite | Task | pi-adapted pack | Official pack (pilot) |
|---|---|---|---|
| v1 | `py-url-normalize` | 0.8. 20 turns, 42K generated tokens. | 0.8. 21 turns, 38K generated tokens. |
| v1 | `rs-borrow-split` | 0.0. 7 turns, 6K generated tokens. | Passed |
| v3 | `oss-flask-teardown-robust` | 0.67. 47 turns, 17K generated tokens. | 0.67 |
| v3 | `oss-sqlglot-canonicalize-internal-names` | 0.5. 77 turns, 64K generated tokens. | 0.5 |
| v3 | `oss-pennylane-trotter-fragmented` | 0.2. 70 turns, 138K generated tokens, 12 min. | 0.0. 811 turns, 717K generated tokens, 60 min: out of time. |
| v3 | `oss-sqlglot-iso8601-nanos` | 0.67. 65 turns, 23K generated tokens. | Passed |
| v3 | `oss-aiohttp-upgrade-deferred` | Passed. 79 turns, 73K generated tokens. | 0.0. Out of time: a command did not return. |

`oss-pennylane-trotter-fragmented` is the cause of most of the difference in the v3 totals. Without
this task the totals are 493K generated tokens against 727K (−32%).

### tool-eval-bench

Scenarios without full marks in the full run: TC-32, TC-34, TC-43, TC-45, TC-46, TC-47, TC-48,
TC-50, TC-51, TC-57, TC-58, TC-62 and TC-68. Hard Mode, the same in each of the three trials: TC-72,
TC-73, TC-74, TC-76, TC-80, TC-81, TC-82, TC-83 and TC-84.

The full run of the official pack on Basalt 0.5.7 gave 82 and 83 on two seeds. The 87 here is one
run on one seed. It shows no loss without pi. It does not show a gain.

## Promotion (2026-12-01)

| Part | Value |
|---|---|
| Launcher | `configs/msi/serve-inkling-basalt.sh`: `PACK` is now the pi-adapted pack. The MSI runs the copy in `C:\Users\<user>\scripts`. |
| Restart | 10:06 GMT. The model list on port 8100 shows `inkling-2-mini-basalt`, loaded, 262,144 context. A request through the bridge gave the correct answer. |
| GPU memory | 23,952 MiB after load |
| Contract | No change: the same served name, flags, port and reasoning-effort values. |
| Rollback | Restore the launcher copy that has the official pack, then restart the unit. See the commands below. |

Rollback to the official pack, in WSL on the MSI:

```bash
cd /mnt/c/Users/<user>/scripts
cp serve-inkling-basalt.sh.bak.official-pack-20261201 serve-inkling-basalt.sh
systemctl --user restart inkling-basalt.service
# The served name does not change. Check the pack in the command line of the server:
tr '\0' ' ' < /proc/$(systemctl --user show -p MainPID --value inkling-basalt.service)/cmdline; echo
```

The command line must show `/home/<user>/basalt-0.5.7/models/Inkling-2-Mini-NVFP4-MX8.basalt`.

To edit the launcher copy instead, keep the directory in the value:
`PACK=${BASALT_PACK:-$B/models/Inkling-2-Mini-NVFP4-MX8.basalt}`. The file name alone does not work,
because the launcher checks the path before it changes to `$B`. A variable that you set in a shell
does not reach the unit. For a rollback that lasts until the next start of WSL, without a file change:
`systemctl --user set-environment BASALT_PACK=/home/<user>/basalt-0.5.7/models/Inkling-2-Mini-NVFP4-MX8.basalt`,
then restart the unit.

**Reasoning effort.** The adapter is for effort `high`, the server default. A client that sends
`reasoning_effort: none` uses the adapter outside its training. For that level the model card names
a different adapter (`harness-hub/Inkling-2-Mini-pi-adapted-preview`), which is not installed.

## Production restarts

During the gates the endpoint served the candidate and was busy with the checks.

| Date | Time (GMT) | Pack after the restart | Reason |
|---|---|---|---|
| 2026-11-30 | 22:22 | pi-adapted | Start of the gates |
| 2026-12-01 | 00:13 | official MX8 | End of the gates |
| 2026-12-01 | 10:06 | pi-adapted | Promotion |

## Not run

- VulcanBench v1 and v3 for the official pack on Basalt 0.5.7.
- A second run of each check.
- TC-58 alone on more seeds.
- Effort `none`, `low` and `max`. The effort-`none` adapter.
- pi 1.7.0, the version of the model card.
- Long-context needles, concurrency, vision. The vision section of the pack is the same as in the
  official pack.

## Files on the MSI

| What | Where |
|---|---|
| Pack | `~/basalt-0.5.7/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt` |
| Official pack (rollback) | `~/basalt-0.5.7/models/Inkling-2-Mini-NVFP4-MX8.basalt` |
| Release, adapter and merged release | `~/inkling-pi/` (`base`, `adapter`, `merged`, about 40 GB) |
| Build log | `~/inkling-pi-pack.log` |
| Gate logs and results | `~/runs/pi-adapted-basalt-*` (main log: `pi-adapted-basalt-gates.log`) |
| VulcanBench runs | `~/VulcanBench-main/runs/` (attempts that started on 2026-11-30 from 22:27 GMT) |
