# Inkling 2 Mini on Strata 0.2.19 (pilot)

**Status:** not production. One pilot run on 2026-11-22. Report:
`benchmarks/lane-assessments/report-msi-inkling-2-mini-strata.md`.

**These scripts are not the scripts of that run.** The run used earlier versions (commit `8a0e969`).
The review of PR #151 found problems in them, and these versions correct those problems. The new versions
passed `test-window.sh` and a check with Strata's mock engine (API key, cleanup). They have not run on
the GPU.

| File | Use |
|---|---|
| `fetch.sh` | Downloads the engine, the control package (the HTTP server), the SQ-20 pack, the vision shard, the tokenizer and the chat template to `~/inkling`. Each file has a pinned source and a SHA-256. Unpacks the archives, builds the tokenizer folder (`prep.py`) and writes `~/inkling/SETUP_OK`. Any failure stops it. |
| `prep.py` | Builds the tokenizer folder and prints Strata's own VRAM plan per context. `fetch.sh` runs it. |
| `pilot.sh` | The pilot. Needs a free GPU and `SETUP_OK`. Does not stop or start a service. Sizes the context, then runs smoke, reasoning probe, tool call, vision, coding prompts, tool-eval-bench full + Hard Mode and VulcanBench v1 through pi. |
| `window.sh` | The maintenance window on the MSI, and the only script that touches production: it stops the active lane, runs `pilot.sh` to a deadline, cleans up and restores the lane that was active. |
| `vision.py` | One image, asks for the headline and a description. |
| `test-window.sh` | Stub tests for `window.sh` and `fetch.sh`. No GPU, no systemd, no network. |

`pilot.sh` also uses `../pi-adapted-exl3/ab-pi.py`, and `window.sh` uses `../pi-adapted-exl3/lib-prod.sh`.

## Run

```bash
bash configs/msi/inkling2-mini-strata/fetch.sh          # about 21 GB; production stays up
bash configs/msi/inkling2-mini-strata/pilot.sh --check  # changes nothing
systemd-run --user --unit inkling-window --collect bash "$PWD/configs/msi/inkling2-mini-strata/window.sh"
```

`window.sh` stops production. Read it before you start it. On a machine with a free GPU, run `pilot.sh`
directly.

## Rules in the scripts

- **Production.** `window.sh` checks the inputs before it stops production. Its trap restores the lane
  that was active after an error, the deadline or a cancel.
- **Deadline.** The window is 120 minutes (`BUDGET_MIN`), of which 10 are kept for cleanup. `pilot.sh`
  gets one deadline for all its steps, the sizing included. A step does not start without its minimum
  time, and `timeout` stops it at the deadline.
- **Context.** `pilot.sh` tries 131,072, then 65,536, then 32,768 tokens. A context passes when VRAM
  after load is under 30,500 MiB and two decode samples are both 60 tok/s or more. At 262,144 the 5090
  is full and decode falls to about 20 tok/s.
- **Key.** The server listens on all interfaces, because the VulcanBench containers reach it on the LAN
  address. Each run makes a key (`$RUN/api-key`), and all clients send it.
- **Cleanup.** The server runs in its own process group. Cleanup stops only that group and the `vb-pi-`
  containers that started after the run's VulcanBench setup.
- **Results.** Each run writes to a new directory, `~/runs/inkling-<date>-<time>/`. Labels contain the
  context that was used. The VulcanBench price entry is a run-local file (`VULCANBENCH_PRICING`).
- **Reasoning effort.** There is one arm. Strata renders effort `none` for all requests.
- **Not included.** `benchmarks/throughput/benchmark_v2.py` does not work with Strata (see the report).

Tests: `bash configs/msi/inkling2-mini-strata/test-window.sh`.

From Git Bash, set `MSYS_NO_PATHCONV=1` before `wsl.exe` commands with `/mnt/c/...` arguments.
