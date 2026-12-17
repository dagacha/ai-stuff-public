# Inkling 2 Mini pi-adapted as a Basalt pack

**Status:** production since 2026-12-01 10:06 GMT. Pack built on 2026-11-30. The gates ran one time,
on 2026-11-30 from 22:22 to 00:13 GMT, on the production lane. Report:
`benchmarks/lane-assessments/report-msi-inkling-2-mini-pi-adapted.md`.

| Check | pi-adapted pack | Official pack |
|---|---|---|
| tool-eval-bench 2.5.1.dev14, full, seed 42 | 87 | 83 |
| tool-eval-bench, Hard Mode, seed 42 | 53 | 53 |
| Safety warnings, full run | TC-34, TC-58 (critical) | TC-34, TC-42, TC-58 (critical) |
| VulcanBench v1 through pi 1.5.2 | 50/52 | 51/52 |
| v1 generated tokens / turns / agent time | 219K / 411 / 35 min | 252K / 465 / 33 min |
| VulcanBench v3 through pi | 19/23 | 19/23 |
| v3 generated tokens / turns / agent time | 631K / 889 / 60 min | 1.44M / 1,917 / 202 min |
| GPU memory after load, 262K context | 23,908 MiB | 24,080 MiB |

The tool-eval-bench column for the official pack is Basalt 0.5.7 with the MX8 pack (2026-11-27). The
VulcanBench column is the pilot on `main` at `f26eaea` with the DQ8 pack; it was not repeated on
Basalt 0.5.7, so the engine update is part of that difference. One run of each check. A difference
of one or two tasks is not significant.

`harness-hub/Inkling-2-Mini-pi-adapted` is a LoRA (r = 32) on `thinkingmachines/Inkling-2-Mini`,
trained inside the pi coding agent at reasoning effort `high`. Its model card reports about 40% fewer
output tokens through pi, with the same accuracy when time is not the limit.

Basalt has no LoRA option. These scripts merge the adapter into a copy of the official release and
build a pack with Basalt's own converter.

| File | Use |
|---|---|
| `merge-lora.py` | Adds the adapter to the attention projections of a copy of the release. All other bytes are copied. CPU and numpy only. |
| `test-merge-lora.py` | Tests for `merge-lora.py` on a small synthetic release. No GPU, no network. |
| `build-pack.sh` | Downloads the release and the adapter, runs the merge, runs `tools/convert/convert.py --checkpoint`. Does not use the GPU. Production stays up. |
| `gates.sh` | The gates, **on the production lane**: swaps `inkling-basalt.service` to the pack, runs a smoke check, tool-eval-bench (full + Hard Mode) and VulcanBench through pi, then restores the production pack in a trap. |
| `teb-result.py` | Prints the scores of tool-eval-bench result files. Fails if a run has a missing or excluded scenario. |
| `test-gates.sh` | Tests for `gates.sh` and `teb-result.py`. Stubs only: no GPU, no systemd, no docker, no network. |

## Why a full-precision base is not necessary

- The official release stores the experts as NVFP4 and MXFP8, and the attention projections as BF16.
- The adapter changes only the attention projections `wq_du`, `wk_dv`, `wv_dv` and `wo_ud`
  (96 tensors, 24 layers). Its `vllm/` copy uses the tensor names of the release.
- Thus the merge changes 96 BF16 tensors. The experts keep the bits of the release.

## Run

```bash
$BASALT_HOME/.venv/bin/python configs/msi/inkling2-mini-pi-adapted/test-merge-lora.py
systemd-run --user --unit inkling-pi-pack --collect bash -c \
  "bash '$PWD/configs/msi/inkling2-mini-pi-adapted/build-pack.sh' > ~/inkling-pi-pack.log 2>&1"
```

Result: `~/basalt-0.5.7/models/Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt`. The work files are in
`~/inkling-pi` (`base`, `adapter`, and a merge directory that the script removes at the end, about
40 GB). The `merged` directory of the build of 2026-11-30 is not used again.

For another engine directory, set `BASALT_HOME`. The pack goes into its `models`:

```bash
BASALT_HOME=~/basalt-0.8.0 bash configs/msi/inkling2-mini-pi-adapted/build-pack.sh
```

If `~/basalt-0.5.7/models` still has the pack, a build is not necessary. Check it, then link it:

```bash
N=Inkling-2-Mini-pi-adapted-NVFP4-MX8.basalt
echo "ed2efe69780621d22732d0c51809e9a51db9d232aa84fcf8e2e059c63361a28a  $HOME/basalt-0.5.7/models/$N" | sha256sum -c &&
  ln ~/basalt-0.5.7/models/$N ~/basalt-0.8.0/models/$N
```

## Gates

```bash
systemd-run --user --unit inkling-pi-gates --collect bash "$PWD/configs/msi/inkling2-mini-pi-adapted/gates.sh"
```

`gates.sh` does not stop the endpoint, but the endpoint serves the candidate and is busy during the
run (about 5 hours with `v1` and `v3`). Read it before you start it.

- **Swap.** The launcher reads `BASALT_PACK`. The script sets it in the user manager environment and
  restarts the unit. A restart of WSL also removes the variable.
- **Restore.** At the end the script sets `BASALT_PACK` to the pack that production served at the
  start, restarts the unit, waits for that pack, then removes the variable. It does not use the
  launcher default, which can be a different pack. If a step fails, the log names it
  (`restore-environment`, `restore-production`) and the exit status is not 0.
- **Lane switch during the run.** If the unit is stopped or a rollback lane is active at the end, the
  script removes its variable and does not restart the unit. The check and the restart are not one
  atomic step: do not switch lanes in the last seconds of a run.
- **Containers.** VulcanBench runs with a `TMPDIR` of this run. At the end the script stops only the
  `vb-pi-` containers that mount a directory below it.
- **tool-eval-bench.** A run is a result only if each scenario has a grade. Hard Mode is three runs,
  one for each trial (`pi-adapted-basalt-teb-hm3-1.json` to `-3.json`), and the log shows the scores,
  deployability, responsiveness and warnings of each trial. The run of 2026-11-30 used one
  `--trials 3` run (`pi-adapted-basalt-teb-hm3.json`).
- **Environment.** `SUITES` (default `v1 v3`), `SKIP` (`teb`, `vulcan`), `PACK`, `KEEP=1` (the
  candidate stays at the end).
- **Results.** `~/runs/pi-adapted-basalt-*`. The main log is `pi-adapted-basalt-gates.log`.
- **Baselines.** tool-eval-bench: `../inkling2-mini-basalt/teb-057.sh` on Basalt 0.5.7 with the MX8
  pack. VulcanBench: the pilot of 2026-11-22 and 2026-11-23, on `main` at `f26eaea` with the DQ8
  pack. The VulcanBench baseline was not repeated on Basalt 0.5.7.

Manual rollback, if the script stops before its trap runs. `ORIG` is the pack in the line
`production pack:` of the log:

```bash
systemctl --user set-environment BASALT_PACK="$ORIG" && systemctl --user restart inkling-basalt.service
tr '\0' ' ' < /proc/$(systemctl --user show -p MainPID --value inkling-basalt.service)/cmdline; echo
systemctl --user unset-environment BASALT_PACK   # after the command line shows $ORIG
```

## Notes

- **Rounding.** The merge calculates `W + 2 * B @ A` in float32 and stores BF16. The update is small:
  the BF16 rounding error is 0.67 of the norm of the update. The converter then rounds the
  projections to Q8_0, which is a larger step. Only the gates can show that the adapter keeps its
  effect in the pack.
- **Reasoning effort.** The adapter is for effort `high`, the production default. Do not use it at
  effort `none`.
- **pi version.** The model card used pi 1.7.0. The MSI benchmarks use pi 1.5.2.

From Git Bash, set `MSYS_NO_PATHCONV=1` before `wsl.exe` commands with `/mnt/c/...` arguments.
