# Inkling 2 Mini on Basalt

**Status:** production since 2026-11-23, with the NVFP4-MX8 pack since 2026-11-27. The engine is Basalt 0.8.0
(engine of record since 2026-12-16; 0.5.7 before).
Since 2026-12-01 the pack is the pi-adapted one (`../inkling2-mini-pi-adapted/`).
The launcher is `configs/msi/serve-inkling-basalt.sh` and the unit is
`configs/msi/inkling-basalt.service`. The MSI runs the launcher copy in `C:\Users\<user>\scripts`.
Pilot runs on 2026-11-22 and 2026-11-23. Report:
`benchmarks/lane-assessments/report-msi-inkling-2-mini-basalt.md`.

There are two groups of scripts here.

## Checks on the live lane

These scripts send requests to the lane that serves port 8101. They stop nothing. They were
corrected after the review of PR #157, so they are not the same as the copies that ran on
2026-11-27 from `C:\Users\<user>\inkling\scripts`.

| File | Use |
|---|---|
| `smoke.py` | 8 checks on port 8101: model list, two decode runs, a fresh 27K-token prompt, a tool call (one call, with an ID, for the city of the request), `tool_choice: none` (text and no structured call), reasoning field, one image (the words of its headline). One more check, printed separately: the tool call again, streamed through port 8100. |
| `teb-057.sh` | tool-eval-bench (full + Hard Mode, three trials) with the arguments of the pilot. Prints the mean of the three trials. |
| `ab-teb.sh` | A/B helper: Hard Mode at seeds 1 to 5 and one full run at seed 1, for the build that serves port 8101. |
| `ab-scen.sh` | A/B helper: selected scenarios at seeds 1 to 10. Hard Mode scenario IDs are permitted. |
| `hm-compare.py` | Compares two tool-eval-bench logs scenario by scenario. |
| `build-057.sh` | Clones tag `v0.5.7`, builds the `inkling2` engine only and downloads the NVFP4-MX8 pack (19.6 GB; set `PACK_SHA256` to check it). Does not use the GPU. The default directory is `~/basalt-0.5.7`, the rollback build: the script refuses to run while a server runs from its build directory. Set `BASALT_BUILD_DIR` for a new build. For another tag, also set `BASALT_REF`. Tags without `requirements.txt` (0.8.0) need `uv`: the build makes `.venv`. |
| `test-helpers.sh`, `test-smoke.py` | Tests for the scripts above and for `../switch-lane.sh`. Stubs only: no GPU, no systemd, no network. |

```bash
python3 configs/msi/inkling2-mini-basalt/smoke.py
bash configs/msi/inkling2-mini-basalt/teb-057.sh
bash configs/msi/inkling2-mini-basalt/ab-teb.sh new
bash configs/msi/inkling2-mini-basalt/ab-scen.sh new "TC-42 TC-81"
bash configs/msi/inkling2-mini-basalt/test-helpers.sh && python3 configs/msi/inkling2-mini-basalt/test-smoke.py
```

- **Results.** `teb-057.sh`, `ab-teb.sh` and `ab-scen.sh` write each invocation to a new directory in
  `~/runs`, and they print a score only for a run of that invocation that completed. Their exit
  status is 1 if a run failed. `ab-scen.sh` also fails if a requested scenario has no grade.
- **Which build.** The two builds have the same served name. `ab-teb.sh` writes the command line of
  the server to `build.txt` in its directory.

## Pilot scripts (historical)

**Do not run these while `inkling-basalt.service` is active.** They are the scripts of the pilot of
2026-11-22 and 2026-11-23, when ThinkingCap was production, with the paths changed. The runs used
copies in `C:\Users\<user>\inkling\scripts`. The versions here passed `bash -n` and have not run
from this location.

| File | Use at the time of the pilot | Problem on the live Basalt lane |
|---|---|---|
| `build.sh` | Clones `jesdga95/basalt` `main`, builds the `inkling2` engine only and downloads the NVFP4-DQ8 pack (19.7 GB, SHA-256 checked) to `~/basalt`. Does not use the GPU. | `~/basalt` is the rollback build. A run changes it. |
| `pipeline.sh` | Stopped production, served the model on port 8103 at effort `high`, ran the checks and restored production in a trap. | It does not stop `inkling-basalt.service` (`production-units.sh` does not know the unit), so it loads a second model on the same GPU. If production runs from `~/basalt`, its cleanup (`pkill -f ~/basalt/bin/basalt`) also stops the production server. |
| `prod-teb.sh` | tool-eval-bench (full + Hard Mode) on live production. | It sends the ThinkingCap model name. Basalt 0.8.0 answers it with Inkling, so the result has the wrong label (0.5.7: status 404). Use `teb-057.sh`. |
| `prod-tc58.sh` | Scenario TC-58 on live production: seeds 42, 43, 44 at temperature 0.6 and 1.0. | The same. Use `ab-scen.sh TAG TC-58`. |

`pipeline.sh` also uses `../pi-adapted-exl3/lib-prod.sh`, `../pi-adapted-exl3/ab-pi.py` and
`../inkling2-mini-strata/vision.py`.

The commands of the pilot, for the record only:

```bash
bash configs/msi/inkling2-mini-basalt/build.sh
systemd-run --user --unit basalt-pilot --collect bash "$PWD/configs/msi/inkling2-mini-basalt/pipeline.sh"
```

Environment of `pipeline.sh`:

| Variable | Default | Use |
|---|---|---|
| `SKIP` | empty | Steps to skip: `vision coding teb v1 none`. `v1` skips the VulcanBench step for all suites. |
| `SUITE` | `v1` | VulcanBench suite. |
| `HARD_END_MIN` | 135 | The VulcanBench step stops this many minutes after production stopped. |
| `SCEN`, `SEEDS` | empty, `42` | Run only these tool-eval-bench scenarios, one time for each seed, then restore. |

## Notes

- **Model name.** The name in the pack has spaces. The server gets `--alias inkling-2-mini-basalt`.
- **Key.** Each pilot run made a key. pi 1.5.2 sends the `apiKey` value of `models.json` as the key,
  so the pilot script writes the key itself into the pi configuration. Production has no key.
- **Context.** The pilot script tries 262,144 tokens, then 131,072. A context passes at 60 tok/s or more.
- **Basalt version.** Production uses tag `v0.8.0` since 2026-12-16 (see the report). Tag `v0.5.7` in
  `~/basalt-0.5.7` is the rollback. The packs in the two directories are hard links to the same files. The pilot used `main` at `f26eaea`. Release 0.5.5
  has a tool-call defect (issue #540).
- **Monitor: still exposed (2026-12-16).** 0.8.0 keeps the recent requests and replies. The launcher copy
  that runs on the MSI shows them without a key on ports 8100 and 8101 (`/api/monitor`). The launcher in
  the repository puts that page, `/status` and the model controls on `127.0.0.1:8104`, but only after you
  install it **and** restart the unit. Steps and checks: "Production and rollback" in the report. A
  rollback to 0.5.7 puts `/api/logs` and `/status` on the API port again (0.5.7 has no monitor).
- **Update or A/B.** Change `B` and `PACK` in the launcher copy on the MSI, then restart
  `inkling-basalt.service`. Give `PACK` with its directory. Basalt opens its listener first and then
  loads the weights in the background, so `/health` can answer while the weights load and the GPU
  is not free. Do a completion to know that the model is ready (`smoke.py`).
- **Lane switch.** `bash configs/msi/switch-lane.sh qwen38-exl3` (or `inkling-basalt`) stops the other
  lanes first and is done only when the target answers a completion through port 8100.
- **Unit.** `inkling-basalt.service` is rendered and installed by
  `sync-to-runtime.sh` (`${WIN_DEPLOY}` in it is expanded at install time).
  `cp configs/msi/inkling-basalt.service ~/.config/systemd/user/` is not valid on its
  own — it would leave a literal `${WIN_DEPLOY}` in the unit. A restart of the
  service is not necessary.
  The same sync step installs the launcher (`serve-inkling-basalt.sh`) into
  `$WIN_DEPLOY/scripts/` — without it the unit's ExecStart points at a missing
  file.
- **Seeds.** In the recorded runs with a fixed seed, the three trials of a Hard Mode run had the same
  points. Use different seeds to see the spread.

From Git Bash, set `MSYS_NO_PATHCONV=1` before `wsl.exe` commands with `/mnt/c/...` arguments.
