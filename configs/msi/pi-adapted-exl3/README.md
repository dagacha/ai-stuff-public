# Qwen3.8-27B pi-adapted on the EXL3 lane

**Status:** not production. This lane was production on 2026-11-20 from 10:09 GMT for about
8 hours. The owner then asked for the rollback, and ThinkingCap is the production model again.
The repo launcher has the ThinkingCap arm as its default. Before you change a client, see which
model runs: `curl -s http://<bridge>:8100/v1/models`. Report: `benchmarks/lane-assessments/report-msi-qwen3.8-27b-pi-adapted.md`.

The scripts in this directory are copies. They run from `C:\Users\<user>\piadapt`
(the piadapt deployment copy in WSL), and the paths in them point there. `promote.sh` and
`exl3/install-candidate.sh` are the exceptions: they run from this checkout.

## Production

| File | Use |
|---|---|
| `promote.sh` | `bash promote.sh`: install the repo launcher with the default arm changed to the pi-adapted arm, and restart. `bash promote.sh rollback`: return to ThinkingCap. The script checks the unit path, the kit, and the backup before it changes a file. If the restart or the check fails, it puts the previous launcher back and restarts. |
| `test-promote.sh` | Tests for `promote.sh` with stubs (no GPU, no systemd): `bash test-promote.sh`. |
| `lib-prod.sh` | Functions for the runners that stop production: remember and restore the active units, check the test port, wait for the new server process. |
| `test-lib-prod.sh` | Tests for `lib-prod.sh` and `exl3/install-candidate.sh` with stubs. |
| `../qwen38-exl3-canary/pi-55-mtp-262k-vision.env` | The pi-adapted arm. |
| `kit-default-thinking.py` | Adds `--default_thinking` to the kit server. Its result is part of `deployment-kit-81ba06e.patch`. It is also the upgrade for a kit that has an older patch. |
| `test-kit-thinking.py` | Control matrix for the thinking switches of the kit server: `python3 test-kit-thinking.py <kit>/tools/serve_openai.py`. |

The unit runs `<checkout>/configs/msi/serve-qwen38-exl3.sh` (see `../qwen38-exl3.service`).
`promote.sh` stops if the unit runs a different file.

## Build the checkpoint

| File | Use |
|---|---|
| `exl3/download-bf16.sh` | Download the BF16 base model and the adapter at pinned revisions. |
| `exl3/merge.py` | Merge the LoRA into the base model, one shard at a time. Use `--dtype f32`. |
| `exl3/pipeline.sh` | Merge, convert to EXL3 5.5bpw, serve on 8102, run the gates, run VulcanBench through pi, restore production. |
| `exl3/serve-pi-exl3-test.sh` | Test launcher for the converted checkpoint on port 8102. |
| `exl3/install-candidate.sh` | Move a tested candidate to the production path and run `promote.sh`. It puts the old checkpoint back if a step fails. |

Commands, in this order (WSL). The pipeline does not download: it waits for the log line of the
download unit. The converter is `../thinkingcap38-exl3/convert.py` from this checkout; it needs
the calibration files in the venv (`../thinkingcap38-exl3/fetch-cal.sh`).

```bash
systemd-run --user --unit piadapt-bf16-dl --collect bash <checkout>/configs/msi/pi-adapted-exl3/exl3/download-bf16.sh
systemd-run --user --unit piadapt-exl3 --collect bash <checkout>/configs/msi/pi-adapted-exl3/exl3/pipeline.sh
```

`download-bf16.sh` exits with status 1 if a download fails. It writes a success file only when both
downloads are complete; the pipeline waits for this file and stops if the download unit ends
without it.

The pipeline stops the production units that are active, and starts the same units again at the end.
It writes the new checkpoint to a candidate directory
(`~/models/harness-hub/Qwen3.8-27B-pi-adapted-EXL3-5.5bpw-candidate`). It refuses to write to the
`MODEL_DIR` of the production arm or of the two rollback arms. Its exit status is not 0 if a gate,
a suite (also one with errored or skipped tasks), or the production restore fails
(`systemctl --user status piadapt-exl3`, log `~/runs/piexl3-pipeline.log`).

To put a good candidate in production (the build of 2026-11-19 was made before this rule and is
already in `MODEL_DIR`):

```bash
bash <checkout>/configs/msi/pi-adapted-exl3/exl3/install-candidate.sh
```

The script checks the candidate before it stops production. It moves the old checkpoint to
`…-EXL3-5.5bpw.old-<date>-<time>` and keeps it. If the move or `promote.sh` fails, it puts the old
checkpoint back at the production path and starts the service again.

## Benchmarks through pi

| File | Use |
|---|---|
| `update-benches.sh` | Install VulcanBench `main` and tool-eval-bench 3.0.0 (pinned) next to the older pinned versions. |
| `install-pi-wsl.sh` | Install Node and pi 1.5.2 in WSL under `~/opt`. |
| `patch-vulcanbench-pi.py`, `vulcanbench-pi-linux.patch` | Local Linux port of the VulcanBench pi harness. The script is the source; the patch is its output. Both give the same code. |
| `run-pi-vulcan.sh` | llama.cpp arms (adapter, base `xhigh`, base thinking off) through pi. Stops production. The default `PLAN` is the four suite runs in the report. |
| `run-pi-prod.sh` | The live production model through pi. Does not stop production. It stops if the server does not list the model id. |
| `vstatus.py` | Raw attempt counts of the pi runs for each suite and model. Not final suite results. |

## Tests without pi (llama.cpp, UD-Q6_K + LoRA)

| File | Use |
|---|---|
| `download.sh` | Download the base GGUF and the LoRA GGUF. |
| `serve-piadapt-test.sh` | llama.cpp test server. The LoRA can be switched for each arm. |
| `run-stage-a.sh`, `ab-pi.py` | tool-eval-bench arms and the four realistic coding prompts. |
