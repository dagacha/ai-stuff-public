# Inkling 2 Mini benchmarks on local Macs

## M4 Pro serving status

As of December 5, 2026, Splash 1.7.7 (upgraded from 1.7.4 via Homebrew `incoai/tap/splash`) is the default server for Inkling on the 48 GB M4 Pro. The server was left running after the December 5 check; stop it with `~/omlx-models/stop.sh` when not in use. Splash loads the existing `mlx-community/Inkling-2-Mini-oQ4e-mtp` checkpoint from `~/omlx-models/inkling-2-mini-oq4e-mtp` and uses the separate DFlash2 draft at `~/.local/share/splash/inkling-draft`. oMLX 0.8.4 stays installed as the fallback server and uses the checkpoint's bundled DSpark draft.

The launcher (`~/omlx-models/start.sh`) runs Splash with `--persistent-cache` (32.0 GiB automatic SSD prefix-cache quota), `--allowed-host <laptop>`, `int8` KV cache, `bf16` activations, and a 1,010,000-token server context limit. Splash 1.7.7 also enables mid-conversation tool declarations in place, tool-call and reasoning-tag fixes, and idle prefix-cache memory release.

1. On the M4 Pro, run `~/omlx-models/start.sh` and wait for Splash to print `Ready`.
2. In another terminal, run `pi --model splash_m4pro/inkling-2-mini-oq4e-mtp`. An authenticated Pi request returned `INKLING_READY` during setup.
3. To stop Splash, run `~/omlx-models/stop.sh`. To serve with oMLX again, stop Splash first, then run `~/omlx-models/start-omlx.sh`. Use `~/omlx-models/stop-omlx.sh` to stop that server.

The launcher binds to `0.0.0.0:8000`. The local Pi provider in `~/.pi/agent/models.json` uses `http://127.0.0.1:8000/v1`, the `openai-completions` API and the existing key from `~/.omlx/apikey`. Pi allows 131,072 context tokens and 8,192 output tokens for this model. An unqualified `pi` command still uses the MSI default.

### Splash and oMLX on the same checkpoint

Splash (November 28) and oMLX (November 29) ran the original M4 Pro prompts, in the original order, on the same machine. Each server received one warm-up and three requests per workload. The client omitted reasoning and sampling overrides. The table shows median client time to first content or reasoning token (TTFT) and median client decode rate, including reasoning tokens.

| Workload (output cap) | Splash TTFT | oMLX TTFT | Splash tok/s | oMLX tok/s |
|---|---:|---:|---:|---:|
| Haiku (200) | 0.33 s | 0.29 s | 33.0 | 21.7 |
| 4,671 input tokens (50) | 0.41 s | 0.46 s | 42.8 | 18.3 |
| 18,605 input tokens (50) | 0.34 s | 0.64 s | 55.6 | 18.8 |
| Ten facts about volcanoes (800) | 0.34 s | 0.32 s | 33.1 | 22.4 |

Splash decoded 1.5–3.0 times as fast across these workloads. oMLX delivered the first token slightly sooner on both short inputs. The volcano answers varied in length. Median output was 496 tokens on Splash and 638 on oMLX.

Cache reuse matters for the two filler prompts. On the first 4,671-token request, both engines reported zero cached tokens. Splash took 13.87 s to first token and oMLX took 20.00 s. On the first 18,605-token request, Splash took 44.77 s with 4,640 tokens reused and oMLX took 61.60 s with 4,096 reused. On each repeat, they reused 18,592 and 18,604 tokens respectively. The subsecond medians describe repeated prompts.

A separate short coding trial paired a file-read tool call with an independent cache-fix prompt. Both servers returned the requested path and a correct fix in all three trials. Median combined time was 12.0 s on Splash and 16.0 s on oMLX. This trial measured individual requests. Full agent sessions and concurrent requests remain untested.

### Splash 1.7.7 check (December 5, 2026)

After upgrading Splash from 1.7.4 to 1.7.7 on the M4 Pro, the endpoint was verified on `http://127.0.0.1:8000` (unauthenticated `/v1/models` returned HTTP 401; authenticated `/v1/models` listed `inkling-2-mini-oq4e-mtp`). On startup, the calibrated 1-lane 16-row decode step dropped from 167.80 ms (1.7.4) to 155.68 ms (1.7.7, -7.2%). On the 58-token `"Reply with exactly: INKLING_READY"` smoke check (46 reasoning tokens), end-to-end time dropped from 1.55 s (37.4 tok/s; server 40.2 tok/s at 3.0 tok/cycle) on 1.7.4 to 1.32 s (43.8 tok/s; server 47.6 tok/s at 3.6 tok/cycle) on 1.7.7.

A four-workload check (warm-up plus three streaming runs per workload, no reasoning or sampling overrides) used reconstructed prompts because the November 28 prompt strings are not stored in the repo:

| Workload (output cap) | 1.7.7 prompt tokens | 1.7.7 TTFT (median) | 1.7.7 tok/s (median) | 1.7.7 server `tok/cycle` |
|---|---:|---:|---:|---:|
| Haiku (200) | 22 | 0.32 s | 31.3 | 2.7–3.0 |
| ~4K filler (50) | 4,142 | 0.44 s | 36.5 | 2.8–4.5 |
| ~16K filler (50) | 16,902 | 0.27 s | 41.6 | 2.6–5.4 |
| Ten facts about volcanoes (800) | 23 | 0.30 s | 26.5 | 2.0–2.1 |

On the first run of each filler prompt, Splash 1.7.7 prefilled 4,142 fresh tokens in 13.92 s (298 tok/s) and 12,774 fresh tokens (16,902 total, 4,128 cached) in 47.21 s (271 tok/s). All three volcano runs hit the 800-token output cap (compared with a 496-token median in the November 28 run). Against the November 28 Splash 1.7.4 medians, 1.7.7 improved the calibrated startup step and smoke check and lowered cached TTFT on three of four workloads, but measured lower decode medians across all four reconstructed workloads (31.3 vs 33.0, 36.5 vs 42.8, 41.6 vs 55.6, and 26.5 vs 33.1 tok/s) and lower cold prefill rates (271–298 vs 312–337 tok/s). Because the prompts were reconstructed and speculative acceptance varies by output, those four rows are not a strict apples-to-apples comparison.

## M1 Max serving status

Since December 15, 2026, Splash 1.8.1-m1 has served `Qwen4-35B-A3B-6bit` on the 64 GB M1 Max at `http://127.0.0.1:8000/v1` and `http://100.<tailscale-ip-2>:8000/v1`. The server uses the existing API key and Pi provider. Requests for the legacy `Inkling-2-Mini-oQ4e-mtp` ID also reach Qwen4. The server uses vision, RadixArk DFlash2, int8 KV, a 40 GiB Metal budget, and a 256K context limit. The persistent SSD cache has a 4 GiB quota. [Splash M1 release](https://github.com/paperniuk/splash/releases/tag/1.8.1-m1) · [6-bit checkpoint](https://huggingface.co/mlx-community/Qwen4-35B-A3B-6bit/tree/019909c5435af1b764de1d342cfd710d1e90fbcb) · [DFlash2 draft](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2/tree/cb9d9b21871526620506c9a6fb4d3f5ffff1bdc7)

The user LaunchAgent `com.dagacha.splash-inkling` starts Splash at login and restarts it after an exit. The launcher and `server.log` are under `~/.local/share/splash-m1`. Under `qwen4`, the active runtime is `runtime-1.8.1-m1` and the active cache is `prefix-cache-1.8.1-m1`. The previous runtime and cache are available for rollback. The launcher reads the API key from `~/.omlx/settings.json` when it starts.

- Check readiness with `curl -fsS http://127.0.0.1:8000/ready`. Confirm the Pi client with `pi --model omlx/Qwen4-35B-A3B-6bit --print 'Reply with exactly: QWEN_READY'`.
- To restart Splash gracefully, run `launchctl kill SIGTERM "gui/$(id -u)/com.dagacha.splash-inkling"` and wait for `/ready` to return HTTP 200.
- To restore the 128K limit on Splash 1.8.1-m1, set `--max-context 128K` in `serve.py` and restart. The previous launcher is saved as `serve-qwen4-1.8.1-m1-128k.py` in the same directory.
- To restore Qwen4 on Splash 1.7.7-m1, save the current launcher and install the previous launcher. Wait for `/ready` to return HTTP 200, then check the Qwen4 model ID with the command above.

  ```bash
  (
    set -e
    splash_root="$HOME/.local/share/splash-m1"
    saved_launcher="$splash_root/serve-qwen4-1.8.1-m1.py"
    if [ ! -e "$saved_launcher" ]; then
      cp -p "$splash_root/serve.py" "$saved_launcher"
    fi
    install -m 600 "$splash_root/serve-qwen4-1.7.7-m1.py" "$splash_root/serve.py.next"
    mv "$splash_root/serve.py.next" "$splash_root/serve.py"
    launchctl kill SIGTERM "gui/$(id -u)/com.dagacha.splash-inkling"
  )
  ```

- To restore Inkling on Splash 1.7.6-m1, install the saved launcher and restart the LaunchAgent. Wait for a new `Ready · mlx-community/Inkling-2-Mini-oQ4e-mtp` line in `server.log`. Then run `pi --model omlx/Inkling-2-Mini-oQ4e-mtp --print 'Reply with exactly: INKLING_READY'`.

  ```bash
  splash_root="$HOME/.local/share/splash-m1"
  install -m 600 "$splash_root/serve-inkling-1.7.6-m1.py" "$splash_root/serve.py.next" &&
    mv "$splash_root/serve.py.next" "$splash_root/serve.py" &&
    launchctl kill SIGTERM "gui/$(id -u)/com.dagacha.splash-inkling"
  ```

- To serve Inkling with oMLX, run the block below. It disables and unloads Splash, then waits up to 30 seconds for port 8000 to become free. It starts oMLX with its existing settings and key only after the port is free.

  ```bash
  (
    set -e
    splash_job="gui/$(id -u)/com.dagacha.splash-inkling"
    launchctl disable "$splash_job"
    launchctl bootout "$splash_job"

    for attempt in {0..30}; do
      port_status=0
      lsof -nP -iTCP:8000 -sTCP:LISTEN >/dev/null || port_status=$?
      case "$port_status" in
        0) ;;
        1) break ;;
        *) exit "$port_status" ;;
      esac
      if [ "$attempt" -eq 30 ]; then
        printf 'Port 8000 is still in use. Check its listener before starting oMLX.\n' >&2
        exit 1
      fi
      sleep 1
    done

    omlx_root="$HOME/.omlx"
    cd "$omlx_root"
    mkdir -p logs
    nohup env -u OMLX_API_KEY /Applications/oMLX.app/Contents/MacOS/omlx-cli serve \
      --headless --base-path "$omlx_root" --model-dir "$omlx_root/models" \
      --host 0.0.0.0 --port 8000 --log-level info \
      </dev/null >logs/headless.log 2>&1 &
    printf '%s\n' "$!" >headless.pid
  )
  ```

  Check `~/.omlx/logs/headless.log` for `Application startup complete`, then check authentication and run the Inkling Pi command above.

### Pi configuration

Merge the provider settings below into `~/.pi/agent/models.json`. Add the Qwen4 entry to the provider's `models` array and keep the other entries. On the M1 Max itself, set `baseUrl` to `http://127.0.0.1:8000/v1`. Set `contextWindow` to `262144` for the Qwen4 entry and any `Inkling-2-Mini-oQ4e-mtp` entry for this server. Set both to `131072` after you restore a 128K launcher. The previous settings are in `~/.pi/agent/models.pre-qwen4-256k.json` on the M1 Max.

```json
{
  "providers": {
    "omlx": {
      "baseUrl": "http://100.<tailscale-ip-2>:8000/v1",
      "api": "openai-completions",
      "compat": {
        "supportsDeveloperRole": false,
        "supportsReasoningEffort": true,
        "supportsUsageInStreaming": true,
        "maxTokensField": "max_tokens"
      },
      "models": [
        {
          "id": "Qwen4-35B-A3B-6bit",
          "name": "Qwen4 35B A3B 6-bit (Splash, MacBook M1 Max)",
          "reasoning": true,
          "input": ["text", "image"],
          "contextWindow": 262144,
          "maxTokens": 8192,
          "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 },
          "thinkingLevelMap": { "off": "none", "minimal": null, "medium": null, "xhigh": "xhigh" }
        }
      ]
    }
  }
}
```

Merge the `omlx` entry below into `~/.pi/agent/auth.json` and replace the placeholder with the existing Splash API key. [Pi credential convention](../../configs/agents/pi-model-config.md#credentials-authjson)

```json
{
  "omlx": { "type": "api_key", "key": "<existing Splash API key>" }
}
```

### Qwen4 256K validation (December 15, 2026)

The launcher uses `--max-context 256K` (262,144 tokens). Splash and Pi both reported that limit for Qwen4 and the legacy ID. The tests used the 6-bit weights, RadixArk DFlash2 draft, and int8 KV. The first prompt tested marker retrieval with a cold cache. The follow-up and the independent prompt ran together.

| Request | Input tokens | Cached tokens | Time to first token | Total time |
|---|---:|---:|---:|---:|
| Cold near-limit prompt | 260,022 | 0 | 374.98 s | 376.54 s |
| Cached follow-up | 260,035 | 260,000 | 4.59 s | 10.04 s |
| Independent prompt | 14,018 | 0 | 21.79 s | 22.33 s |

All three requests returned the expected markers. Splash reported zero KV spill to SSD, and macOS recorded zero swap-outs. Readiness returned HTTP 200 over Tailscale, and a short request through Pi passed.

### Qwen4 upgrade benchmark (December 15, 2026)

Both builds used the same 6-bit Qwen4 weights, RadixArk DFlash2 draft, int8 KV cache, BF16 activations, and 128K context limit. The tests streamed responses at temperature 0 with thinking disabled. Short prompts generated 320 tokens per request. Each row shows the median of three runs per build. The baseline ran first.

| Workload and metric | Splash 1.7.7-m1 | Splash 1.8.1-m1 | Change |
|---|---:|---:|---:|
| One request, decode rate | 59.74 tok/s | 63.13 tok/s | +5.7% |
| Two concurrent requests, combined end-to-end rate | 87.24 tok/s | 94.31 tok/s | +8.1% |
| Cold 9,947-token prompt, time to first token | 11.51 s | 11.19 s | −2.8% |
| Cached repeat, time to first token | 99.9 ms | 99.1 ms | −0.8% |

Both builds retrieved all three markers. The cold runs reused zero tokens, and each repeat reused 9,920 of 9,947 tokens. Splash 1.8.1-m1 passed checks for authentication, the legacy model ID, text, image input, and a structured tool call. `/ready` returned HTTP 200 over loopback and Tailscale. The new build started with a fresh persistent cache.

### Qwen4 qualification (December 6, 2026)

Qwen4 6-bit ran on a temporary loopback port while Inkling remained on port 8000. Both passed authentication, text, image input, and the two Pi file tasks below. An initial Qwen4 run asked for confirmation on an ambiguous staging fixture. Both models received the same revised fixture. Each row records one run.

| Workload | Inkling on Splash 1.7.6-m1 | Qwen4 on Splash 1.7.7-m1 |
|---|---:|---:|
| Pi staging settings edit | 6.86 s | 4.30 s |
| Pi incident report from a log | 4.26 s | 3.18 s |
| Cold marker retrieval at about 63K tokens | 134.72 s | 81.52 s |
| Marker retrieval near 128K after extending the 63K prompt | 209.03 s | 98.43 s |

The 128K request reused 62,816 of 127,643 tokens on Inkling and 57,344 of 127,659 on Qwen4. Qwen4 kept its routed experts in memory and streamed about 15.5 GiB of embedding weights from SSD. Peak Metal allocation was 30.0 GiB, and the Mac recorded no additional swap-outs during the Qwen4 run. After the cutover, the loopback and Tailscale endpoints required the existing key, the legacy model ID returned Qwen4, and Pi returned `QWEN_READY` under the new ID.

## M1 Max Splash and oMLX check (December 5, 2026)

The 64 GB M1 Max with a 32-core GPU ran the same local `mlx-community/Inkling-2-Mini-oQ4e-mtp` checkpoint on all three servers. The live oMLX 0.8.4 server on port 8000 was the baseline. oMLX 0.8.5 ran on a test port with the same bundled DSpark and LoopCD settings. The community Splash 1.7.6-m1 port ran on a separate test port with the Inco DFlash2 draft, int8 KV cache, BF16 activations, a 128K context limit, and a 4 GiB persistent SSD cache. Official Splash requires M3 or newer. [oMLX 0.8.5 release](https://github.com/jundot/omlx/releases/tag/v0.8.5) · [Splash M1 port release](https://github.com/paperniuk/splash/releases/tag/1.7.6-m1) · [Official Splash requirements](https://github.com/incoai/splash#quick-start)

All three endpoints returned HTTP 401 without a key and HTTP 200 with a key. Each model returned `INKLING_READY`. Splash measured 80.06 ms for a one-lane, 16-row decode step. After a full restart, Splash restored 4,384 of 4,399 prompt tokens from disk. Client time to first token was 0.24 s after the restart and 7.39 s on the initial uncached request.

Each server received the same four prompts, three times each, after two smoke requests. The client used streaming with usage and kept each server's default sampling and reasoning settings. The table shows median client time to first token (TTFT) and decode rate for the two repeats. The decode rate includes reasoning tokens. The M4 Pro check used different prompt text.

The table compares complete serving configurations. Splash used DFlash2, int8 KV, and BF16 activations. Both oMLX versions used bundled DSpark and unquantized KV.

| Workload (output cap) | Input tokens | oMLX 0.8.4 TTFT / tok/s | oMLX 0.8.5 TTFT / tok/s | Splash 1.7.6-m1 TTFT / tok/s |
|---|---:|---:|---:|---:|
| Haiku (200) | 25 | 0.21 s / 40.2 | 0.21 s / 41.4 | 0.18 s / 66.1 |
| ~4K filler (50) | 4,399 | 0.35 s / 34.3 | 0.32 s / 31.9 | 0.17 s / 65.3 |
| ~16K filler (50) | 17,699 | 0.65 s / 32.0 | 0.52 s / 30.9 | 0.13 s / 57.9 |
| Ten facts about volcanoes (800) | 23 | 0.21 s / 36.2 | 0.21 s / 38.4 | 0.17 s / 49.1 |

First-pass 4K TTFT was 11.74 s on oMLX 0.8.4, 10.58 s on oMLX 0.8.5, and 7.39 s on Splash. The first 16K request extended the 4K prefix. It reused 4,398 tokens on both oMLX versions and 4,384 on Splash. TTFT was 36.80 s, 32.73 s, and 23.96 s respectively. Splash reused the filler prefixes on repeats and processed the short prompts fresh. The median volcano output varied from 584 to 629 tokens across the three servers.

In separate oMLX 0.8.5 checks, the server completed the 4,399-token prompt with affine8 KV, bundled DSpark, and LoopCD active. With the external `incoai/Inkling-2-Mini-DFlash2` draft and LoopCD, the server returned `INKLING_READY` twice and logged 84–85% draft acceptance. The test servers stopped after the checks. oMLX 0.8.4 continued serving on port 8000 that day.

## November 21 oMLX and EXO benchmarks

The November 21, 2026 tests used a MacBook Pro M4 Pro (48 GB) and a MacBook Pro M1 Max (64 GB). EXO 0.3.70 served `mlx-community/Inkling-2-Mini-4bit` (17.3 GB). oMLX 0.8.2 served `mlx-community/Inkling-2-Mini-oQ4e-mtp` (16.5 GB as reported by oMLX), which includes a DSpark drafter.

## Decode and time to first token

**Status:** historical measurements from November 21, 2026.

**37.5 tok/s** was the reported oMLX M4 Pro result for a short prompt with a 200-token output cap. The two servers used different checkpoint layouts. The archived results lack a common decode timing record for every row, a same-checkpoint MTP on/off test, and a matched long-context comparison.

| Server and machine | Workload | Client TTFT | Reported decode |
|---|---|---:|---:|
| oMLX, M4 Pro | Short prompt, 200-token cap | 0.28 s | 37.5 tok/s |
| oMLX, M4 Pro | Nominal 4K filler prompt | 0.47 s | 29.5 tok/s |
| oMLX, M4 Pro | Nominal 16K filler prompt | 1.20 s | 29.8 tok/s |
| oMLX, M4 Pro | Long generation, 584 output tokens | 0.29 s | 35.7 tok/s |
| EXO, M4 Pro, unquantized 16-bit KV | Short prompt, 200-token cap | 0.37 s | 23.5 tok/s |
| EXO, M4 Pro, unquantized 16-bit KV | Nominal 4K filler prompt, warm prefix | 0.63 s | 20.0 tok/s |
| EXO, M4 Pro, unquantized 16-bit KV | Nominal 16K filler prompt, warm prefix | 0.67 s | 17.6 tok/s |
| EXO, M4 Pro, unquantized 16-bit KV | Long generation, 496 output tokens | 0.46 s | 21.0 tok/s |

The available records do not establish the prefix-cache state for the oMLX M4 Pro filler rows. The M1 Max report listed **22.9–30.5 tok/s** across oMLX runs and **21.7–23.4 tok/s** across EXO runs with unquantized 16-bit KV. These ranges aggregate different requests, and the per-run records needed to pair them are missing. EXO's reported short-prompt rates on the M4 Pro and M1 Max were close (23.5 and 23.4 tok/s). That observation alone leaves the decode bottleneck undetermined. The M5 Ultra was outside the test set. The historical GPU result (96–136 tok/s on ThinkingCap Qwen3.8-27B EXL3) used a different model and workload.

### Reproducing the timing

The archived OpenAI-compatible client warmed up each server, then sent each text prompt three times with streaming and usage enabled. It omitted `reasoning_effort` and `enable_thinking`. The paired EXO checkpoint template uses effort 0.9 by default. EXO forwards the effort to the template, where `reasoning_effort: "none"` or `enable_thinking: false` alone requests effort 0. Effort 0 can still produce reasoning tokens. The output token counts include reasoning.

- **Client TTFT** measures request start to the first nonempty content or reasoning delta. It includes request handling, cache reuse or prefill, and delivery.
- **Client decode estimate** is `(completion_tokens - 1) / (time to stream end - TTFT)`. It uses API usage for output tokens and includes delivery overhead after the first delta.
- **EXO server decode** comes from `generation_stats.generation_tps` in an SSE comment. The archived client looked for `gen_tps`, so it falls back to its client estimate with this revision. Sequential EXO uses mlx-lm's generated-token count (including the first token) divided by elapsed time since the timer resets at the first generated token. Batched EXO uses `(generated_tokens - 1) / (last_token_time - first_token_time)` for responses with at least two tokens and a positive span, and reports zero otherwise. Record the generator mode alongside the server rate.
- **Prefill compute** needs a timer around the synchronized model work on the fresh prompt tokens. Use the same timing boundary in both servers and exclude queueing, prefix restore, and decode. oMLX 0.8.2 reports server-side model TTFT in streamed `prompt_eval_duration` for this model. EXO can reuse earlier `prompt_tps` on an exact prefix hit. Keep these API values separate from prefill-only measurements.

The filler generator used approximately four characters per target token. For example, the archived EXO script's nominal 16K prompt encodes to **18,605 tokens** with the pinned 4-bit tokenizer, its chat template, and default effort. This is a reconstruction of the fixture. The historical 16K summaries lack per-run API counts and combine inconsistent timing boundaries, so they cannot give a matched prefill comparison. The reported EXO 8-bit client TTFTs were **8.9 s** at nominal 4K and **50 s** at nominal 16K, both without recorded prefix reuse.

For a paired run, fix the machine, checkpoint, rendered input token count, output cap, effort, and sampling settings. Warm the model first. For cold-cache measurements, confirm that zero prompt tokens were reused. For warm-cache measurements, prime both arms with the same rendered prefix and submit the same request in both arms. Record and match `usage.prompt_tokens_details.cached_tokens` for the pair. Save total prompt and output counts, client TTFT, and separate server timings. Calculate fresh input as total prompt tokens minus cached tokens. To measure MTP's contribution, change only `mtp_enabled`, reload the same checkpoint, and check the logs in both runs.

## EXO setup and KV cache

### Pinned single-Mac setup

The packaged EXO app's mlx-lm does not support `inkling2_loop`. This source setup uses [EXO a60b9569](https://github.com/exo-explore/exo/commit/a60b95698ca81737d367443674dd5563cbc9559b), its pinned [mlx-lm 6b572ab1](https://github.com/ml-explore/mlx-lm/commit/6b572ab1b531dd8fd2d13f6f36a89c2eccda18ea), and the Inkling package from [jundot/mlx-lm 0c4c991](https://github.com/jundot/mlx-lm/tree/0c4c99192230f1943dd468d297f0b8a64ae7b7c2/mlx_lm/models/inkling2). The latter is the local M1 Max port source. The recipe runs one full model on one Mac.

Install the Apple Command Line Tools with `xcode-select --install` if needed. Install Homebrew and follow the installer's shell setup. The first line below loads Homebrew into the current shell from the default Apple Silicon prefix. If your prefix differs, use the path printed by the installer. [Homebrew installation instructions](https://docs.brew.sh/Installation)

Install [Rust with rustup](https://rustup.rs/) and ensure `$HOME/.cargo/bin` is on `PATH`. The local build used Python 3.13.13, Rust 1.100.0, and maturin 1.16.0.

```bash
eval "$(/opt/homebrew/bin/brew shellenv)"
brew install uv node macmon
rustup toolchain install 1.100.0
export RUSTUP_TOOLCHAIN=1.100.0

git clone https://github.com/exo-explore/exo.git
cd exo
git checkout --detach a60b95698ca81737d367443674dd5563cbc9559b
(
  cd dashboard &&
  npm pkg set --json 'allowScripts={"esbuild@0.25.12":true,"fsevents@2.3.3":true}' &&
  npm ci && npm run build
)

uv sync --python 3.13.13 --locked
uv pip install 'mlx==0.32.4' 'mlx-vlm==0.8.0'
uv pip install --no-deps 'mlx-lm @ git+https://github.com/ml-explore/mlx-lm.git@6b572ab1b531dd8fd2d13f6f36a89c2eccda18ea' 'anyio==4.11.0'
uvx --from maturin==1.16.0 maturin build --release \
  --manifest-path rust/exo_rs/Cargo.toml --interpreter .venv/bin/python --out target/inkling-wheels
uv pip install --no-deps --force-reinstall target/inkling-wheels/exo_rs-*.whl

git init target/inkling-port
git -C target/inkling-port fetch --depth 1 https://github.com/jundot/mlx-lm.git 0c4c99192230f1943dd468d297f0b8a64ae7b7c2
git -C target/inkling-port checkout --detach FETCH_HEAD
MLX_LM=$(.venv/bin/python -c 'import importlib.util, pathlib; print(pathlib.Path(importlib.util.find_spec("mlx_lm").origin).parent)')
cp -R target/inkling-port/mlx_lm/models/inkling2 "$MLX_LM/models/"
```

Use npm 11.20.0 for the dashboard command above. The two approvals allow the install scripts for the locked dashboard dependencies. The base `uv sync` and MLX wheels avoid building MLX from source, which needs full Xcode. The local Rust build replaces the `exo_rs` wheel that macOS 27 dyld rejected.

Apply these changes to the copy in `$MLX_LM/models/inkling2/`:

| File | Change |
|---|---|
| `checkpoint.py`, `layers.py` | Import the same symbols from `mlx_lm.models.switch_layers` instead of `mlx_lm.layers.moe`. |
| `kernels.py` | Import `row_threads, scalar` from `mlx_lm.kernels._common` instead of `mlx_lm.kernels.common`. |
| `model.py` | Import `PipelineMixin` from `mlx_lm.models.pipeline` and `gather_last_axis` from `mlx_lm.models.base`. Import `shard_experts_inplace` from `mlx_lm.models.muse_spark`. Replace the `splice` import with the function from the pinned port's `target/inkling-port/mlx_lm/layers/common.py`, placed after the imports. |

Add `"inkling2_loop": "inkling2"` to `MODEL_REMAPPING` in `$MLX_LM/utils.py`. In EXO's `src/exo/worker/engines/mlx/models/inkling/`, add `inkling2_loop` to `spec.py`'s `model_types`. In `family.py`, import `Model` from `mlx_lm.models.inkling2` as `Inkling2Model`, and add an `Architecture` with `model_type="inkling2_loop"` and `model_class=Inkling2Model` to `FAMILY.architectures`. Copy the existing architecture's `OutputParser` that uses `parse_inkling`. Leave `tensor_parallel` unset for the new entry.

Use the 4-bit checkpoint at [revision 9856dc53](https://huggingface.co/mlx-community/Inkling-2-Mini-4bit/tree/9856dc53edead71405f8348930937c3638ff21a2), the revision recorded in the M1 Max download metadata. For a fresh setup, download that revision into EXO's default model directory:

```bash
uvx --from huggingface-hub hf download mlx-community/Inkling-2-Mini-4bit \
  --revision 9856dc53edead71405f8348930937c3638ff21a2 \
  --local-dir "$HOME/.exo/models/mlx-community--Inkling-2-Mini-4bit"
```

In that revision's `config.json`, add `vision_config.text_hidden_size` with value `2304` before loading. The current checkpoint already includes the field.

This EXO revision listens on `0.0.0.0:52415`. Reachable hosts can use the inference API and instance controls without credentials. Before starting EXO, use a trusted isolated network or block inbound TCP 52415 from other hosts on every reachable network. Run the benchmark client through `127.0.0.1:52415`. If using a firewall, confirm from another host that the Mac's API port is unreachable.

Start EXO with `uv run --no-sync exo` so uv keeps the ported mlx-lm. Register `mlx-community/Inkling-2-Mini-4bit` as a custom model with `backends = ["MlxMetal"]` and `supports_tensor = false` before launching it.

### M4 Pro 8-bit experiment

The historical short-prompt record reports **34.0 tok/s** with 8-bit KV versus **23.5 tok/s** with unquantized 16-bit KV (+44.7%). The M4 Pro run's local patch and per-run receipts are unavailable, so the result is provisional. In particular, the record cannot establish which cache members were converted, which group size was used, or whether the experiment explicitly bypassed the prefix cache or just missed it.

The pinned EXO source sets `KV_BITS=None` and `KV_GROUP_SIZE=32`. Single-Mac prefill and sequential decode both inherit mlx-lm's default `quantized_kv_start=5000`. EXO passes zero only in its pipeline-prefill path. For the short-prompt rerun, set `quantized_kv_start=0` explicitly on both single-Mac `stream_generate` calls, in both arms. Changing `KV_BITS` to 8 alone leaves nested `CacheList` members untouched. The pinned quantizer only calls `to_quantized()` on top-level entries, and `RotatingKVCache.to_quantized()` is unimplemented. Verify the actual cache type, dtype, and any quantization metadata for the full- and sliding-attention visits before using the results. Save the nested quantizer patch and the values of `kv_bits`, `kv_group_size`, and `quantized_kv_start` with the measurements.

Launch both arms with `uv run --no-sync exo --no-batch` and confirm `using SequentialGenerator (batching disabled)` in the runner log after loading the model. The benchmark route alone leaves the selected generator unchanged. Batched decode does not use the sequential generator's KV settings. Sequential generation still consults the prefix cache for ordinary chat. For a controlled bypass, use EXO's `POST /bench/chat/completions` with `use_prefix_cache: false` in both arms and verify zero cached prompt tokens. The benchmark route also suppresses early EOS, so keep the route fixed for the pair.

## oMLX setup and long context

Install [oMLX 0.8.2](https://github.com/jundot/omlx/releases/tag/v0.8.2) from the `macos26-27` DMG in `/Applications`. The local M1 Max used [oQ4e-mtp revision 3eea0427](https://huggingface.co/mlx-community/Inkling-2-Mini-oQ4e-mtp/tree/3eea042751cd296b7266628a8342c1749242e1fe). Use the data root (`OMLX_ROOT`) and model directory (`MODEL_ROOT`) from the [M1 Max runbook in PR #149](https://github.com/dagacha/ai-stuff/pull/149). Place the checkpoint under `$MODEL_ROOT/mlx-community/Inkling-2-Mini-oQ4e-mtp` with `mtp.safetensors` present. With the server stopped, merge `mtp_enabled: true` into the `models.Inkling-2-Mini-oQ4e-mtp` entry in `$OMLX_ROOT/model_settings.json`. For a new file, use:

```json
{
  "version": 2,
  "models": {
    "Inkling-2-Mini-oQ4e-mtp": { "mtp_enabled": true }
  }
}
```

oMLX can enable MTP when it first discovers a model. It preserves an existing per-model setting. Follow **Start the headless server** and **Verify the model and DSpark** together in the [M1 Max runbook](https://github.com/dagacha/ai-stuff/pull/149). Its launcher binds the app-bundle CLI to loopback and writes `$OMLX_ROOT/logs/headless.log`, which its smoke check reads. The check confirms an authenticated completion, a successful DSpark load, MTP activation, and a nonzero draft-attempt count in that run. Follow the same runbook for authenticated tailnet access. The plain `Inkling-2-Mini-4bit` checkpoint failed to load in oMLX 0.8.2 with a VLM weight-name mismatch.

The default memory guard ceiling changes with available memory. The M4 Pro session observed a 14.9 GB ceiling. For a separate short-context test, `--memory-guard-gb 30` enables the guard and persists the `custom` tier with a configured ceiling of 30 GiB. The static memory ceiling and Metal cap can lower the effective ceiling. For the M1 Max long-context setup, stop the server and merge `memory.prefill_memory_guard: true`, `memory.memory_guard_tier: "aggressive"`, and `scheduler.chunked_prefill: true` into `$OMLX_ROOT/settings.json`. Start without the custom limit flag and confirm the startup log shows `Memory guard: on (tier: aggressive)`.

**M1 Max measurement.** With unquantized 16-bit KV, the 105k-token run peaked at 43.6 GB in process footprint. The follow-up produced **8 output tokens from 129,399 input tokens** in **137.70 s end to end**, with a **45.4 GB** peak process footprint. The log recorded 104,448 tokens restored from SSD and 24,951 tokens left to prefill. The effective input rate was about 940 tok/s including restore and generation. The oMLX enforcer's observed 50.0 GB ceiling was tighter than the 51.8 GB Metal cap. After the request, the process footprint fell to about 16.7 GB as completed-request KV moved to the SSD cache. The configured 131,072-token Pi window is a separate value. See the [companion measurement and settings](https://github.com/dagacha/ai-stuff/pull/149).

**TurboQuant.** On the M1 Max, oMLX 0.8.2 rejected TurboQuant for Inkling 2's composite `CacheList` because it cannot store and restore its quantized KV members. The load guard applies even with prefix storage disabled. This release has no supported 8-bit mode for this model. The aggressive tier raises the admission ceiling and chunked prefill limits activation spikes. Both retain unquantized KV.

## KV sizing and two-Mac limits

The 24-layer checkpoint loops over layers 6 through 17 (zero-indexed) three times, for 48 visits. Each visit has 8 KV heads of width 128. K and V together cost 4 KiB per token per visit at two bytes per value. The historical records lack a direct cache dtype capture. Record the actual dtype in a rerun and preserve the model's native dtype. The EXO port's specialized prefill kernel requires BF16 query, key, and value tensors.

- **oMLX 0.8.2** uses growing KV at all 48 visits, for **192 KiB/token** of unquantized 16-bit KV payload. The measured M1 Max process footprint also includes weights, activation buffers, convolution state, and runtime overhead.
- **The pinned EXO port on the M1 Max** uses full KV at 8 visits and rotating KV at 40 visits, with a 1,024-token sliding window. Its unquantized 16-bit payload after the windows fill is **32 KiB/token plus 160 MiB** of window KV. The historical M4 Pro 8-bit cache layout is unverified.
- **Dense-cache sizing example.** With 8-bit affine KV and 32 values per group, each group needs 32 bytes of data plus 2 bytes each for the scale and bias. A fully dense cache at 48 visits would therefore cost **108 KiB/token**. A decimal 55 GB budget devoted entirely to dense KV gives about **280k tokens at unquantized 16-bit** or **497k at 8-bit**. These payload estimates exclude all other memory costs and do not establish cluster capacity.

The EXO registration above provides no Inkling 2 tensor-parallel strategy. The benchmarks used a full model on one Mac at a time. No pipeline or tensor-sharded Inkling 2 run was validated across the two Macs.

For scale, the pinned [upstream mlx-lm tensor sharder](https://github.com/jundot/mlx-lm/blob/0c4c99192230f1943dd468d297f0b8a64ae7b7c2/mlx_lm/models/inkling2/model.py) has two ordered reductions per visit, or 96 before logits. On a two-rank ring, at width 2,304 and 16,384 input tokens, an all-16-bit calculation gives `96 × 2,304 × 2 × 16,384 = 7.25 GB` sent per rank. A 1 Gb/s full-duplex link would need at least **58 s** for that transfer alone. If half the reductions use FP32, the estimate is **10.87 GB per rank**, or **87 s**. Actual decode also depends on collective latency and compute. These figures are estimates for this tensor topology. They do not apply to pipeline sharding or establish a network requirement for EXO. Independent Macs running oMLX can serve whole requests through the authenticated tailnet setup above.
