# MacBook M1 Max — Serving Inkling 2 Mini with oMLX

Splash 1.8.1-m1 serves production Qwen4 on port 8000. This guide records the November oMLX setup and serves as an Inkling rollback reference. [Production setup and rollback procedure](../../benchmarks/throughput/inkling-2-mini-local-macs.md#m1-max-serving-status)

Operational doc for serving Inkling 2 Mini on the MacBook M1 Max (64 GB), queryable from the Tailscale network. The performance and memory measurements below are for `mlx-community/Inkling-2-Mini-oQ4e-mtp`. Updated 2026-11-27 for oMLX 0.8.4 (in-place upgrade; LoopCD enabled).

**TL;DR**

| Field | Value |
|---|---|
| Machine | MacBook M1 Max, 64 GB, macOS 27.0.1 — Tailscale `macbook-m1-max` (`100.<tailscale-ip-2>`), LAN name `MacBook-Pro-7.lan` |
| Server after the upgrade | oMLX 0.8.4, headless |
| Access observed November 27 | Listener on `0.0.0.0:8000`. Clients used the main API key. [Deployment record](https://github.com/dagacha/ai-stuff/pull/153) |
| Proposed access controls | Bind to `127.0.0.1:8000`, forward with Tailscale Serve and issue per-client keys. These changes were pending on November 27. |
| Model | `mlx-community/Inkling-2-Mini-oQ4e-mtp` — 16.9 GB Hub download, including the draft head |
| MTP / DSpark | **ON** — bundled drafter (`mtp.safetensors`), adaptive depth ≤ 7, ~75% acceptance |
| LoopCD | **ON** — `loopcd_enabled: true`; ARC-Challenge 69.6 → 71.9, HumanEval 152 → 155/164; costs ~7–10% decode (§3) |
| Speed | **~42–43 tok/s** warm single-stream on 0.8.4 (0.8.2: ~30); **~36–41 with LoopCD on**; ~49 short-burst. Cold-start first request: ~4 |
| Context | oMLX 0.8.2 server test: 129,399 input + 8 output tokens. Pi window configured at 131,072 total tokens |
| Memory (oMLX 0.8.2) | 16.5 GB idle · 43.6–45.4 GB peak at 105–129k input · 16.7 GB after the request (KV paged to SSD). The 0.8.4 rerun is pending. |

---

## Current lane: Splash serving Qwen4 (verified 2026-12-16)

Port 8000 on this machine is no longer oMLX. Splash 1.8.1-m1 serves
`Qwen4-35B-A3B-6bit` (6-bit, vision, reasoning) with a 40 GB memory guard and
a persistent prefix cache. The same server answers to the alias
`Inkling-2-Mini-oQ4e-mtp`, but that alias resolves to the Qwen4 checkpoint —
do not read it as the Inkling rollback lane documented below.

| Field | Value |
|---|---|
| Server | Splash 1.8.1-m1, `--max-context=262144`, `--max-memory=42949672960` |
| Served ids | `Qwen4-35B-A3B-6bit`; alias `Inkling-2-Mini-oQ4e-mtp` (same root) |
| Context | `/v1/models` reports `context_length: 262144` |
| Reasoning | `low`/`high`/`xhigh`, default `high` |
| Pi config | `contextWindow` was 131072; fixed to 262144 on 2026-12-16 |
| dsh config | `splash_m1max` provider added to the desktop patch layer on 2026-12-16; efforts `off: none` plus `low`/`high`/`xhigh` |

The harness `contextWindow` is a client-side cap. To check the live server
window without trusting a harness config, run an authenticated `GET /v1/models`
and read `context_length` for the selected model. To inspect the launch setting
(`--max-context`), find the port 8000 listener PID with
`lsof -nP -iTCP:8000 -sTCP:LISTEN` and run `ps -ww -p "$PID" -o command=`.
Splash can recover with a smaller memory plan and serve a smaller context while
the launch argument stays unchanged, so use `/v1/models` as the live check.

---

## Why oMLX (and not EXO)

Two candidates serve Inkling 2 on Apple Silicon. Both work; oMLX wins on this machine.

**EXO** (`exo-explore/exo` @ `a60b9569`, built from source): its pinned mlx-lm is too old for the `inkling2_loop` architecture, so it needs a hand-rolled patch — port the `inkling2` package from open PR `jundot/mlx-lm@inkling2-mini` onto the pinned rev (see `~/exo/scripts/patch-inkling2.py`), plus a two-file change in EXO's model registry (`inkling2_loop` in `spec.py` `model_types` + a guarded `Architecture` in `family.py`). This was done and **works** (clean output, tool calls, separate reasoning channel), but:

- no speculative decoding on this path,
- the source build is fragile: every mlx-lm reinstall needs a re-patch, and `uv run` without `--no-sync` reverts it.

**oMLX ≥ 0.8.2** (same author as the mlx-lm PR): ships Inkling 2 support natively — including the **bundled DSpark drafter** (`mtp.safetensors` in the checkpoint, `markov_head_type: rnn_hidden`). Zero patching. The MTP variant of the model is a drop-in: same base weights, plus a 606 MiB draft head. 0.8.4 adds LoopCD decoding and large Inkling 2 speedups. Release chart (M5 Ultra, 0.8.3 → 0.8.4): prefill +54% at 16K and up to +124% at 128K; sampling decode +42% at 4K, +6% at 16K, +100% at 128K. Measured below on M1 Max.

The EXO checkout stays on disk (`~/exo`, model at `~/.exo/models/`) as a fallback; nothing on it is running.

## 1. Install oMLX 0.8.4

Grab the `macos26-27` DMG from the [oMLX releases](https://github.com/jundot/omlx/releases) and install to `/Applications`. The 0.8.4 build is 374 MiB:

```bash
hdiutil attach oMLX-0.8.4-macos26-27.dmg -nobrowse
cp -R /Volumes/oMLX/oMLX.app /Applications/
hdiutil detach /Volumes/oMLX
defaults read /Applications/oMLX.app/Contents/Info.plist CFBundleShortVersionString   # 0.8.4
```

The 2026-11-27 upgrade from 0.8.2 to 0.8.4 swapped the app and kept the `~/.omlx` data root. For a binary-only upgrade, follow the [start procedure](#start-the-headless-server) to confirm the bind and main key source before you stop the old server and replace the app. After starting, verify the expected `memory.memory_guard_tier`.

The GUI normally shows a setup wizard on a fresh install. During the original setup, `omlx-cli start` returned `Could not reach oMLX.app control socket` while the GUI was still on that screen. This guide runs the server directly with `omlx-cli serve --headless`.

To switch to GUI management, first stop the headless server and confirm its listener is gone using [Operations](#operations). If the GUI uses the same data root, it may skip the wizard and start a server immediately when it finds the headless configuration.

## 2. Download the model

Set `OMLX_ROOT` to the data root that contains `settings.json` and `MODEL_ROOT` to the directory where oMLX scans for checkpoints. The defaults below are for a fresh install. On an existing install, check the last startup log for `Base path` and `Model directories`. Without an explicit `--base-path`, oMLX checks `OMLX_BASE_PATH`, then `~/Library/Application Support/oMLX/base-path`, then `~/.omlx`. Model locations can come from `--model-dir`, `OMLX_MODEL_DIR`, or `model.model_dirs` in `settings.json`. Use absolute paths and keep the same values for the later steps.

Choose a checkpoint. oMLX uses the checkpoint directory name as the API model ID. With Python 3 installed, create a standalone downloader environment:

```bash
OMLX_ROOT="$HOME/.omlx"
MODEL_ROOT="$OMLX_ROOT/models"
MODEL_ID=Inkling-2-Mini-oQ4e-mtp
# For the 13.7 GB 3-bit checkpoint, use MODEL_ID=Inkling-2-Mini-oQ3e-mtp.
MODEL_REPO="mlx-community/$MODEL_ID"
MODEL_DIR="$MODEL_ROOT/$MODEL_REPO"

python3 -m venv "$OMLX_ROOT/hf-download-venv" &&
  "$OMLX_ROOT/hf-download-venv/bin/python" -m pip install huggingface_hub &&
  "$OMLX_ROOT/hf-download-venv/bin/hf" download "$MODEL_REPO" --local-dir "$MODEL_DIR" &&
  test -s "$MODEL_DIR/mtp.safetensors"
```

Continue when the download finishes successfully and `mtp.safetensors` exists and is nonempty. Set `OMLX_ROOT`, `MODEL_ROOT`, and `MODEL_ID` again if you open a new shell.

## 3. Enable DSpark / MTP

oMLX gates speculation per model in `$OMLX_ROOT/model_settings.json`. For a new file, use the JSON below with your selected `MODEL_ID` as the key under `models`. In an existing file, set `mtp_enabled` to `true` inside that model's entry, creating the entry if needed. Keep the other fields and model entries.

```json
{
  "version": 2,
  "models": {
    "Inkling-2-Mini-oQ4e-mtp": { "mtp_enabled": true }
  }
}
```

An authenticated completion for the selected model triggers these log markers. Example from a fresh start with oQ4e:

```
Speculative backend selected for .../Inkling-2-Mini-oQ4e-mtp: bundled DSpark (model_type=inkling2_loop, active)
Inkling 2 DSpark drafter loaded: ... block=8 depth=7 adaptive=True target_layers=[5, 23, 41, 48]
MTP path activated for uid=0 (model has mtp_forward, batch=1, primed=0)
MTP[0] ... tok/cycle=1.61 accept=17/27 (63.0%) depth[d1=7/11,d2=4/7,...]
```

Measured on this machine: 1.6–2.45 tok/cycle, 63–75% acceptance. Warm single-stream decode: **~30 tok/s on oMLX 0.8.2, ~42–43 tok/s on 0.8.4** (+40–45%; the release chart's +42% is the 4K sampling case — its 16K case is +6%, so the gain is workload-dependent), ~49 on short bursts. Adaptive depth settles at 1–2 for prose and climbs for predictable text.

### LoopCD decoding (oMLX 0.8.4+)

A decoding option for looped architectures from "Decoding Looped Transformers Better for (Almost) Free": the last loop pass is compared with the first when picking each token. No training, no extra model. Release-notes quality: ARC-Challenge 69.62 → 71.93%, HumanEval 152 → 155 of 164. Documented cost 9–13% decode; measured here ~7–10% (42–43 → 36–41 tok/s).

Per model in `$OMLX_ROOT/model_settings.json`:

```json
{
  "version": 2,
  "models": {
    "Inkling-2-Mini-oQ4e-mtp": {
      "mtp_enabled": true,
      "loopcd_enabled": true
    }
  }
}
```

`loopcd_skip_thinking` (default `false`) is a documented variant; leave it off unless suppressing reasoning. LoopCD and DSpark MTP run together. Verification — the load must log both:

```
LoopCD enabled=True skip_thinking=False
Inkling 2 DSpark drafter loaded: ... block=8 depth=7 adaptive=True target_layers=[5, 23, 41, 48]
```

If the new process reports `Address already in use`, check the port owner with the [stop procedure](#stop-the-headless-server). A previous instance can still be serving old settings.

## 4. Expose on Tailscale

**Proposed configuration.** The steps below describe the intended change from the observed all-interface listener and shared main key.

Keep oMLX on IPv4 loopback and use Tailscale Serve to forward port 8000 only to the tailnet. Serve applies the tailnet access policy. oMLX still requires a bearer API key for both local and proxied requests.

If you previously enabled this Serve mapping, [disable it](#stop-the-headless-server) before starting the setup. With oMLX stopped, merge the fields below into `$OMLX_ROOT/settings.json`. Preserve the other settings and append to any existing `auth.sub_keys` list. For a fresh install, use the example as the initial file. Set file permissions with `chmod 600 "$OMLX_ROOT/settings.json"`.

Reserve `auth.api_key` for administration. Headless mode retains the admin API. Generate a separate key for each inference client and one named `inkling-smoke` for local verification. Use `python3 -c "import secrets; print('omlx-' + secrets.token_urlsafe(24))"` once for each new key. Rotate the main key if it was previously shared with inference clients.

```json
{
  "server": { "host": "127.0.0.1", "port": 8000 },
  "auth": {
    "api_key": "<main administration key>",
    "skip_api_key_verification": false,
    "allow_unauthenticated_inference": false,
    "sub_keys": [
      { "name": "inkling-smoke", "key": "<local smoke-test subkey>" },
      { "name": "pi-client", "key": "<inference subkey for this client>" }
    ]
  }
}
```

For long-context requests, apply the [memory settings](#memory-at-long-context) before starting. [Start oMLX](#start-the-headless-server) with the loopback bind and run the [Serve cutover verification](#verify-the-serve-cutover). Enable Serve only after verification succeeds, including HTTP `401` for both missing and invalid credentials. With Tailscale connected on the Mac, run the following and inspect Serve's status. Follow any Serve setup prompt for the tailnet. [Tailscale Serve CLI documentation](https://tailscale.com/docs/reference/tailscale-cli/serve)

```bash
tailscale serve --bg --tcp=8000 tcp://127.0.0.1:8000
tailscale serve status
```

Expected checks for this configuration:

| Request | Result |
|---|---|
| no key | `401 API key required` |
| wrong key | `401 Invalid API key` |
| inference subkey on `/v1/models` via `127.0.0.1:8000` on the Mac | `200` |
| inference subkey on `/admin/api/global-settings` | `401 Invalid API key` |
| inference subkey on `/v1/models` via `100.<tailscale-ip-2>:8000` from an allowed tailnet device | `200` |
| `MacBook-Pro-7.lan:8000` from another device on the LAN | Connection fails |

**For other machines on the tailnet:**

```
Base URL: http://100.<tailscale-ip-2>:8000/v1
API key:  the dedicated inference subkey for this client
Model:    the selected MODEL_ID from step 2
```

## 5. Pi integration

Set the provider in `~/.pi/agent/models.json`. In an existing file, merge `providers.omlx` and keep the other providers and models. Set the model's `id` to the `MODEL_ID` selected in step 2. For a Pi client on another tailnet device, use the base URL from step 4. Remove any legacy `apiKey` from the `omlx` provider entry.

```json
{
  "providers": {
    "omlx": {
      "baseUrl": "http://127.0.0.1:8000/v1",
      "api": "openai-completions",
      "compat": {
        "supportsDeveloperRole": false,
        "supportsReasoningEffort": true,
        "supportsUsageInStreaming": true,
        "maxTokensField": "max_tokens"
      },
      "models": [{
        "id": "<MODEL_ID>",
        "name": "Inkling 2 Mini MTP (oMLX, MacBook M1 Max)",
        "reasoning": true,
        "thinkingLevelMap": { "off": "none" },
        "input": ["text", "image"],
        "contextWindow": 131072,
        "maxTokens": 8192,
        "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 }
      }]
    }
  }
}
```

Merge the client's inference subkey into `~/.pi/agent/auth.json` on that client. On rotation, replace `omlx.key` there and restart Pi. Keep the other entries and set file permissions with `chmod 600 ~/.pi/agent/auth.json`. See the [Pi credential convention](../agents/pi-model-config.md#credentials-authjson).

```json
{
  "omlx": { "type": "api_key", "key": "<this client's inference subkey>" }
}
```

- Pi sends thinking levels as `reasoning_effort`, and oMLX forwards that value to the Inkling chat template. The `off` mapping sends `none`, which requests effort 0 on both checkpoints. The model can still emit reasoning at effort 0. The server returns reasoning separately from `content` (verified with "Reply with exactly: READY").
- `supportsUsageInStreaming` lets Pi receive the server's token counts and recognize a completion that reached `max_tokens` as requested.
- Pi 1.6.0 treats `contextWindow: 131072` as a combined input and output budget. Its output-cap calculation also reserves at least 4,096 safety tokens. For a full 8,192-token reply, keep Pi's estimated input at or below **118,784 tokens**, including the system prompt, tools, and conversation history. Pi can reduce the output cap to one token near that window's limit. The 0.8.2 direct API test used 129,399 input tokens with an 8-token reply (see [Memory at long context](#memory-at-long-context)).
- **Tool calls work** (verified: `finish_reason: tool_calls` with correct arguments) — usable as a coding agent.
- `model_load_duration` ~3.7 s once warm; first request after idle pays a ~8 s TTFT (model load + warmup).

## Memory at long context

Physical footprint of the server process on **oMLX 0.8.2**, sampled during requests on November 21–22, 2026. Long-context measurements on 0.8.4 with LoopCD enabled are pending.

| Scenario | RAM |
|---|---|
| Idle, model loaded (incl. DSpark draft) | **16.5 GB** |
| Peak during a 105k-token prefill | **43.6 GB** |
| Peak during a 129,399-token prefill | **45.4 GB** |
| Steady after the request | 16.7 GB — completed-request KV is paged to SSD (`$OMLX_ROOT/cache` by default, ~33 GB after the tests, cap 239 GB) |

The oQ4e checkpoint has 24 physical layers. With LoopCD off, its loop schedule runs 40 sliding-window visits and eight full-attention visits. Each growing BF16 K/V cache adds 4 KiB per token (2 tensors × 8 heads × 128 values × 2 bytes). [Checkpoint configuration](https://huggingface.co/mlx-community/Inkling-2-Mini-oQ4e-mtp/blob/3eea042751cd296b7266628a8342c1749242e1fe/config.json)

- **oMLX 0.8.2** stores one `CacheList(KVCache(), ArraysCache(4))` per visit. All 48 K/V caches grow with the sequence, for 192 KiB per token of raw BF16 K/V.
- **oMLX 0.8.4** stores one bounded `windows.ArraysCache` per sliding visit for the key window and convolution state. Each full-attention visit stores two entries, a growing `KVCache` and separate convolution state. LoopCD adds six coda visits (five sliding and one full). The thinking-flags entry is added only when LoopCD is on and `loopcd_skip_thinking` is true. [Cache allocation](https://github.com/jundot/omlx/blob/v0.8.4/omlx/patches/inkling2/model.py#L1565-L1578), [LoopCD reference visits](https://github.com/jundot/omlx/blob/v0.8.4/omlx/patches/inkling2/model.py#L1391-L1408)

| oMLX 0.8.4 mode | Cache entries | Growing BF16 K/V per token |
|---|---:|---:|
| LoopCD off | 40 + 2 × 8 = 56 | 32 KiB |
| LoopCD on, `loopcd_skip_thinking: false` (the setting in §3) | 45 + 2 × 9 = 63 | 36 KiB |
| LoopCD on, `loopcd_skip_thinking: true` | 64 | 36 KiB |

These figures cover growing K/V only. Bounded state and allocator overhead are separate. The 0.8.4 SSD compatibility check rejects the old 48-entry blocks in all three modes. Plan for a cold prompt cache after upgrading. Restoring a newly written 0.8.4 prefix on this Mac is still unverified. [SSD compatibility check](https://github.com/jundot/omlx/blob/v0.8.4/omlx/cache/paged_ssd_cache.py#L2944-L2961)

In the **0.8.2** test, the server restored 104,448 tokens from its paged SSD prompt cache and prefilled the remaining 24,951 tokens. It returned 8 output tokens with `finish_reason=length`. The request took **137.70 s** end to end (~940 input tok/s including the cached prefix). Cold prefill on 0.8.2 ran at 252–340 tok/s. The 131,072-token Pi window is a configuration value. The checkpoint's `model_max_length` of 1,048,576 tokens is an architectural limit.

For long prompts, merge these fields into `$OMLX_ROOT/settings.json` before launch. If the server is already running, restart it to apply the changes. Confirm that the startup log shows `Memory guard: on (tier: aggressive)`.

- Set `memory.prefill_memory_guard` to `true` and `memory.memory_guard_tier` to `"aggressive"` to give oMLX a higher admission ceiling by reserving less RAM for macOS. In the 0.8.2 tests, `balanced` rejected prompts above roughly 117k tokens with `prefill_memory_exceeded`. The aggressive tier changes which requests the guard admits. Each KV cache still uses the same memory for a given sequence.
- Set `scheduler.chunked_prefill` to `true` to bound activation spikes during long prefills.

## Known limitations

- **8-bit KV quantization is not possible** for this model on oMLX 0.8.2, 0.8.4, or `main` (re-verified 2026-11-21 and 2026-11-27 — the 0.8.4 upgrade changed nothing here). Setting `turboquant_kv_enabled: true` + `turboquant_kv_bits: 8` self-disables at load:
  ```
  TurboQuant KV disabled: composite CacheList layers with KVCache members
  have no TQ store/restore path yet
  ```
  Verified in code: inkling2's `make_cache()` returns `CacheList(KVCache(), ArraysCache(4))` for **every** layer visit — the model has no plain-KVCache layers to convert. The TurboQuant conversion itself handles CacheList members fine; the blocker is persistence — the SSD/prompt-cache per-member store path (`_PM_SLICEABLE_SUB_CLASSES = {KVCache, BatchKVCache}`) can't serialize a TurboQuant state inside a CacheList, and the converted NamedTuple state would flatten into a corrupt dense cache on restore. The guard is correctness-motivated and scheme-independent (`affine8` too).

  On 0.8.4 the refusal is silent and different: `_turboquant_eligible` returns early on the model's `dense_kv_attention` flag (the attention kernels read dense keys and values) before reaching any diagnostic, so the composite-cache log line above is the 0.8.2 path only.

  Keep TurboQuant off on this checkpoint to retain SSD prefix caching. Supporting 8-bit KV here requires TurboQuant-aware storage and restore for each member of a `CacheList`.
- **RAM ceiling at long context.** In the 0.8.2 test, the enforcer ceiling was 50 GB and Apple's Metal cap was 51.8 GB. The 129,399-token prefill peaked at 45.4 GB.
- **Headless startup is manual.** The process exits at reboot or shutdown. Run the start command again after reboot.

## Operations

### Start the headless server

Choose the restart path. Use the [stop procedure](#stop-the-headless-server) before you run the launch command.

- **Binary-only upgrade of the wildcard setup:** verify the current main key against the running server before you stop it. On the Mac, send `GET http://127.0.0.1:8000/admin/api/global-settings` without a session cookie. Expect HTTP `401` without credentials and HTTP `200` with the candidate main key as a bearer token. Use the status codes and discard the response body. If you cannot verify the key, leave the server running while you identify the current credential.
  - If `auth.api_key` in `$OMLX_ROOT/settings.json` matches the verified live key, keep the file and run `unset OMLX_API_KEY` in the launch shell.
  - If the file has no key or a different key, export the verified live key as `OMLX_API_KEY` in that shell. A live rotation can replace the key in use while the original environment or CLI override still holds the old value.

  Run `OMLX_BIND=0.0.0.0` in that shell. Keep the existing Pi client configuration. After starting, [verify from a direct client](#verify-a-binary-only-upgrade).
- **Serve cutover:** stop the old server, apply the settings in [§4](#4-expose-on-tailscale), then run `OMLX_BIND=127.0.0.1` in the launch shell. The launcher clears any inherited `OMLX_API_KEY` for this start so oMLX reads the main key from the updated settings file. After starting, [verify locally](#verify-the-serve-cutover) before enabling Serve.

The explicit `--host` takes precedence over `OMLX_HOST`. The CLI saves the chosen bind before it opens the socket. If oMLX scans several model directories, set `MODEL_ROOT` to the comma-separated list that includes the checkpoint's model directory root. The CLI saves that list too.

```bash
(
  cd "${OMLX_ROOT:?Set OMLX_ROOT in step 2}" && mkdir -p logs || exit 1
  : "${MODEL_ROOT:?Set MODEL_ROOT in step 2}" "${OMLX_BIND:?Choose the bind above}"
  case "$OMLX_BIND" in
    0.0.0.0) ;;
    127.0.0.1) unset OMLX_API_KEY || exit 1 ;;
    *) printf 'Expected 0.0.0.0 or 127.0.0.1 for OMLX_BIND\n' >&2; exit 1 ;;
  esac
  nohup /Applications/oMLX.app/Contents/MacOS/omlx-cli serve \
    --headless --base-path "$OMLX_ROOT" --model-dir "$MODEL_ROOT" \
    --host "$OMLX_BIND" --port 8000 --log-level info </dev/null >logs/headless.log 2>&1 &
  printf '%s\n' "$!" >headless.pid
)
```

The app wrapper uses `exec` to run Python, so the PID in `$OMLX_ROOT/headless.pid` is the process that opens the socket. Check `$OMLX_ROOT/logs/headless.log` for the expected `Base path`, `Model directories`, and a fresh `Application startup complete` before verifying the listener.

### Stop the headless server

1. List all port 8000 listeners with `lsof -nP -iTCP:8000 -sTCP:LISTEN`. Use the PID in `$OMLX_ROOT/headless.pid` if it matches the intended listener. If the file is missing or stale, take the PID from the row for the expected oMLX bind. For the wildcard setup, look for IPv4 `*:8000`. For the Serve setup, look for `127.0.0.1:8000`. Serve can have a separate listener on the tailnet address. If the intended bind is free and the old server has exited, the stop is complete. If another process holds the intended bind, investigate the conflict before you start oMLX.
2. Set `OMLX_PID` to the positive numeric PID from the listener row. Check all three items before sending `kill -TERM "$OMLX_PID"`. If any item is unclear, leave the process running and investigate.

   - **Command.** Use `ps -ww -p "$OMLX_PID" -o command=` to confirm that the process is `omlx-server` or the Python command with `-m omlx.cli serve --headless`.
   - **Data root.** Check the data root even when the PID file and listener agree. For the launcher above, run `lsof -nP -a -p "$OMLX_PID" -d cwd,1`. Its working directory (`cwd`) must match `$OMLX_ROOT` and its standard output (descriptor 1) must point to `$OMLX_ROOT/logs/headless.log`. For another launcher, confirm the root from the full command's `--base-path` or a launch record that ties the live process to the root.
   - **Listener.** Use `lsof -nP -a -p "$OMLX_PID" -iTCP:8000 -sTCP:LISTEN` to confirm that it owns the expected bind.

3. Wait for the process to exit and list all port 8000 listeners again. If the same process still owns the expected bind after its graceful shutdown interval, repeat all three checks in step 2 before sending `kill -KILL "$OMLX_PID"`. Recheck all port 8000 listeners and confirm that the intended bind is free before starting oMLX or opening the GUI. To remove an existing Serve mapping, run `tailscale serve --bg --tcp=8000 off` and check `tailscale serve status`.

### Verify a binary-only upgrade

After a fresh start, pause other inference requests to this server until both checks below are complete. On the Mac, confirm the new PID owns an IPv4 `*:8000` listener (`0.0.0.0:8000`). Record the current log line count in the same shell.

```bash
LOG="${OMLX_ROOT:?Set OMLX_ROOT in step 2}/logs/headless.log"
OMLX_PID=$(cat "$OMLX_ROOT/headless.pid") &&
  lsof -nP -a -p "$OMLX_PID" -i4TCP:8000 -sTCP:LISTEN &&
  SMOKE_LINE=$(wc -l <"$LOG")
```

From an existing direct Pi client, send one completion to the selected checkpoint using the client's configured URL and key. Set `MODEL_ID` on that client to the checkpoint directory name from step 2. This check requires `jq` and the [Pi streaming usage setting](#5-pi-integration). It accepts a completion with generated reasoning alone.

```bash
(
  set -o pipefail
  : "${MODEL_ID:?Set MODEL_ID to the selected checkpoint}"
  pi -p --mode json --no-session --no-tools -na --model "omlx/$MODEL_ID" \
    "Write a short paragraph about a bicycle." |
    jq -se --arg model "$MODEL_ID" 'any(.[]; .type == "message_end" and
      .message.role == "assistant" and .message.provider == "omlx" and
      .message.model == $model and
      (.message.stopReason | . == "stop" or . == "length") and
      (.message.usage.output | numbers | . > 0))'
)
```

On the Mac, confirm the fresh log shows `Inkling 2 DSpark drafter loaded:` with the selected checkpoint path. Use `tail -n "+$((SMOKE_LINE + 1))" "$LOG"` in the same shell to read the smoke request's new lines. Require `MTP path activated for uid=` and an `MTP[uid]` summary for that UID with a positive number of attempted drafts (the denominator in `accept=`). A `parked` summary counts. The restart check passes when both the Pi request and its draft check pass.

### Verify the Serve cutover

After a fresh start, run this with Serve off and before sending any other inference requests. The commands require `jq` and use the `MODEL_ID` selected in step 2. They check that the server rejects missing and invalid keys, that the smoke-test subkey can use the inference API, and that the same subkey receives `401` from the admin API.

```bash
(
  set -o pipefail
  : "${OMLX_ROOT:?Set OMLX_ROOT in step 2}"
  : "${MODEL_ID:?Set MODEL_ID in step 2}"
  OMLX_PID=$(cat "$OMLX_ROOT/headless.pid") || exit 1
  LISTENER=$(lsof -nP -a -p "$OMLX_PID" -iTCP:8000 -sTCP:LISTEN -Fn | awk '/^n/ {print substr($0, 2)}') || exit 1
  [ "$LISTENER" = 127.0.0.1:8000 ] || { printf 'Expected oMLX on 127.0.0.1:8000\n' >&2; exit 1; }

  KEY=$(jq -er '.auth.sub_keys[] | select(.name == "inkling-smoke") | .key | strings | select(length > 0)' \
    "$OMLX_ROOT/settings.json") || exit 1
  BASE_URL=http://127.0.0.1:8000

  expect_401() {
    local check=$1 http_code
    shift
    http_code=$(curl --noproxy 127.0.0.1 -sS -o /dev/null -w '%{http_code}' "$@") || return 1
    [ "$http_code" = 401 ] || { printf '%s: expected HTTP 401, got %s\n' "$check" "$http_code" >&2; return 1; }
  }

  expect_401 'Missing key' "$BASE_URL/v1/models" &&
    expect_401 'Invalid key' "$BASE_URL/v1/models" -H 'Authorization: Bearer deliberately-invalid' &&
    expect_401 'Inference subkey on admin API' "$BASE_URL/admin/api/global-settings" -H "Authorization: Bearer $KEY" \
    || exit 1

  curl --noproxy 127.0.0.1 -fsS "$BASE_URL/v1/models" -H "Authorization: Bearer $KEY" \
    | jq -e --arg model "$MODEL_ID" 'any(.data[]; .id == $model)' || exit 1

  PAYLOAD=$(jq -nc --arg model "$MODEL_ID" '{model: $model,
    messages: [{role: "user", content: "Write a short paragraph about a bicycle."}], max_tokens: 300}') || exit 1
  LOG="$OMLX_ROOT/logs/headless.log"
  SMOKE_LINE=$(wc -l <"$LOG") || exit 1
  curl --noproxy 127.0.0.1 -fsS "$BASE_URL/v1/chat/completions" -H "Authorization: Bearer $KEY" \
    -H 'Content-Type: application/json' -d "$PAYLOAD" \
    | jq -e '(.choices[0].finish_reason | . == "stop" or . == "length")
      and (.usage.completion_tokens | numbers | . > 0)' \
    || exit 1

  grep -F 'Inkling 2 DSpark drafter loaded:' "$LOG" | grep -F "/$MODEL_ID " || exit 1
  SMOKE_LOG=$(tail -n "+$((SMOKE_LINE + 1))" "$LOG") || exit 1
  printf '%s\n' "$SMOKE_LOG" | grep -F 'MTP path activated for uid=' &&
    printf '%s\n' "$SMOKE_LOG" | grep -E 'MTP\[[0-9]+\] finish=(stop|length|parked) .*accept=[0-9]+/[1-9][0-9]* '
)
```

The completion check uses the finish reason and generated token count, so it works when all output tokens are reasoning. The new log lines must show at least one attempted draft. A parked summary can satisfy the check, including when zero drafts were accepted.

State under `$OMLX_ROOT` includes `settings.json` for server and auth settings, `model_settings.json` for per-model settings, and `cache/` for paged SSD prompt caches by default. Checkpoints are under `MODEL_ROOT`.

---

**Related**

- [Windows llama.cpp services](../bosgame/project_llm_setup.md)
- [MTP status on Bosgame M5](../bosgame/MTP_STATUS.md)
- [Unified model gateway](../unified-model-gateway.md)
