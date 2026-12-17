# GLM-5.3-Flash (EXL3 4bpw) on 2x DGX Spark with TensorFold

**Status:** STOPPED on 2026-12-15 and kept as the rollback. The head's `:8888`
now serves [DeepSeek V4.1 Flash](deepseek-v4.1-flash-1214-tensorfold.md); that
page has the rollback steps. The text below describes the lane as it was live:
on gn100 + gx10 since 2026-10-01 14:16 BST; on recipe
main **`bf5f945`** (v1.10 + patches 0098–0129) since 2026-10-27 17:02 GMT
and on the recipe's own 4bpw-TensorFold checkpoint since 2026-10-04 (see
[Upgrade log](#upgrade-log)).
Replaces the vLLM TP=3 lane in [glm-5.3-flash-exl3.md](glm-5.3-flash-exl3.md)
(stopped 2026-10-01 14:11, kept as the rollback). External clients still talk
to the head's `:8888`; nothing changed for them.

## Why

The MiaAI-Lab TensorFold recipe serves a 4-bpw EXL3 checkpoint from
two Sparks with 4 concurrent streams, a 1M window per request over a 2.6M
FP8 pool, prompt-state resume, and ~1.5× the single-stream decode of the
vLLM lanes. Moving GLM to the worker pair frees the head (117 GiB) for Qwen,
which benefits from the head's Samsung PCIe 5 NVMe
([hw-baseline](hw-baseline.md); interrupt coalescing turned off 2026-09-30).
The quality gate passed on every number
([report](../../benchmarks/tool-eval/report-2x-dgx-spark-glm-5.3-flash-exl3-tensorfold-ed026ef.md)).

## Layout

| Role | Node | Link | Notes |
|---|---|---|---|
| TensorFold rank 0 + API `:8888` | gn100 (`spark-worker`, Tailscale `100.<tailscale-ip-6>`) | `10.10.4.1` enp1s0f0np0, rocep1s0f0 GID 3 | recipe checkout `~/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold`, `scripts/local.sh` = `WORKER=dgx@10.10.4.2`; benchmark harnesses live here too |
| TensorFold rank 1 | gx10 (`spark-indie`, `100.<tailscale-ip-3>`) | `10.10.4.2` enp1s0f1np1, rocep1s0f1 GID 3 | needs no repo copy; 164 GB checkpoint + DFlash2 rsynced into its HF cache |
| Client endpoint `:8888` | head (`spark-head`, `100.<tailscale-ip-8>`) | `10.10.0.1` ↔ gn100 | `glm-proxy` container, see below; no GLM weights or GPU use |

Single CX7 rail between the two ranks (their other ports point at the head).
The ring's `/32` routes from [ring-cluster.md](ring-cluster.md) stay in place.

Recipe: [MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold](https://github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold),
Apache-2.0, base `nvcr.io/nvidia/pytorch:26.07-py3`. Pins by date:

| Live from | Recipe | TensorFold + patches | Image (`tensorfold-glm53:` tag) | Checkpoint |
|---|---|---|---|---|
| 2026-10-01 | `ed026ef` (v1.4) | v0.5.0 + 52 | `v0.5.0-cefe8bf45d07` | `Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw` @ `9eaebb7c` |
| 2026-10-03 | `1576746` (v1.5) | v0.6.0 + 70 | `v0.6.0-9f73cca659a1` | TR3 kept by pinning it in `local.sh` |
| 2026-10-04 | same | same | same | `Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold` @ `078455ff` (the recipe's default) |
| 2026-10-05 | `eba1a32` (v1.7) | v0.6.0 + 75 | `v0.6.0-c4cab25d2d36` | same |
| 2026-10-07 | `33b50fd` (v1.8) | v0.6.0 + 82 | `v0.6.0-31557ed1cef6` (`sha256:cbb4b3c6…`) | same |
| 2026-10-08 | `549fdc5` (v1.10) | v0.6.0 + 96 | `v0.6.0-a1897d591f70` (`sha256:bc34d7d6…`, per `prepare-v1.10.log.txt`) | same |
| 2026-10-12 | `3fd60df` (main, v1.10 + 11 patches) | v0.6.0 + 107 | `v0.6.0-e66c657a433d` (`sha256:14b5072e…`, per `start-3fd60df.log.txt`; local id `9b00719301e8`) | same |
| **2026-10-27** | **`bf5f945`** (main, v1.10 + 33 patches) | **v0.6.0 + 123** | **`v0.6.0-789e8f3bdfa2`** (`sha256:99fe7496…`, per `prepare-bf5f945.log.txt`; local id `b925352f3515`) | same |

DFlash2 drafter `incoai/GLM-5.3-Flash-DFlash2` @ `bf582e4e` throughout.
The local tag `tensorfold-glm53:v0.6.0` always points at the current pull;
older images stay as untagged ghcr digests on both nodes (rollback = `git
checkout <recipe>` + `./start.sh restart`).

## Settings

All recipe defaults except what `scripts/local.sh` on gn100 sets (receipt
`local.sh.txt`): `WORKER=dgx@10.10.4.2`, `KV_POOL_GIB=11` (upstream 12.5;
gn100 also hosts the benchmark harnesses, and the gate ran with 11) and
`MAX_TOKENS=65536` (upstream 32768 since v1.5, 4,096 before: the reply
budget for a request that omits `max_tokens`, where vLLM allowed the rest of
the window). Until v1.5 the same budget was passed as `--max-tokens 65536`
on the `start.sh` line. Defaults that matter: `PARALLEL=4`,
`CONTEXT=1048576`, `KV=fp8`, `DENSE=q4`, `DRAFTER=dflash2` (CC BY-NC-ND),
`THINKING=1`, `VISION=1` (images and video, data URLs only), `COMM=roce`,
twin RoCE rails since v1.7, `TF_GLM_CACHE_ENTRIES=32`, `TF_GLM_MAX_QUEUED`
unset (v1.8 admission cap; unset queues as before, and a value would refuse
the fifth concurrent request, which the c=4 harness runs need), `ABLIT` off.

Boot figures: rank-0 estimate 88.09 GiB (ed026ef), ~280 s to serve on a
cached image, ~5 min on a new one (kernel compile), 9–13 GiB host memory
available on each rank after boot. Shared KV pool: 2,684,928 tokens on
ed026ef (2,582,528 free at idle), 2,344,960 on v1.5–v1.7, 2,244,608 on v1.8,
2,344,960 again on v1.10, `3fd60df` and `bf5f945` (boot keylines in the receipts). The recipe warns that running out of
unified memory freezes the Spark rather than failing an allocation.

## The proxy (why clients see no change)

`~/glm-proxy/` on the head (sources in the receipts directory):
`proxy.py` is a small aiohttp reverse proxy in a `python:3.12-slim`
image, `--network host`, `restart unless-stopped`. It forwards every request
to `UPSTREAM` unchanged (no timeouts; 512 MB bodies for video) and renames
the response key `reasoning_content` → `reasoning` inside
`choices[].message` and `choices[].delta`, in JSON and in SSE lines, because
vLLM emitted the latter and clients were written against it. TensorFold
accepts both names on input. Since 2026-10-03 it also drops `logprobs`,
`top_logprobs` and `n` from request bodies (TensorFold v0.6.0 answers 400
for them; v0.5.0 ignored them). Everything else is byte-for-byte. Verified
2026-10-01 against both backends (plain, thinking, streaming, tool call,
image) and again after each upgrade.

Since 2026-11-12 it also replaces OpenAI `file` content parts with text
parts. ZCode sends an attached PDF as `{"type": "file", "file": {"filename",
"file_data"}}`, and the engine refuses every part that is not text,
`image_url` or `video_url` with HTTP 400 `this server accepts text parts
only; image, audio and video inputs are unsupported`. The attachment stays
in the session history, so each later turn failed too. The proxy now
extracts the PDF text with `pypdf` (or decodes a UTF-8 text file) and sends
it as text between `[Attached file <name>]` markers. A file it cannot read
(scanned PDF, binary, file id) becomes a one-line note to the model. The
proxy forwards the request with the note and keeps the upstream status: the
note removes the unsupported-part error, but the engine can still refuse the
request for another reason (for example, the context limit). Limits: text
only, no OCR, no page images. The proxy also logs each HTTP 400 to
`docker logs glm-proxy`. Sources, tests and the captured ZCode request shape:
[`receipts/glm-proxy-pdf-2026-11-12/`](receipts/glm-proxy-pdf-2026-11-12/).
Tested through `:8888` on 2026-11-12 with a generated PDF (the model returned
the exact sentence in it), a binary file (200, model reports it cannot read
it) and a plain request. Not yet confirmed from ZCode with a real PDF.

**The last reported live build is from 2026-11-12.** The current sources in
the receipts directory have not been built as an image or deployed on the
head. The local image test reported in PR #144 used the earlier commit
`8c9bdc8`. The current sources differ from the 2026-11-12 build as follows:

- `pypdf==6.21.4` in place of `pypdf==5.*`. Version 5 does not have the fixes
  for GHSA-5849-834g-hvw5 (infinite loop) and GHSA-cggf-277g-3q54 (memory use
  in the page tree).
- PDF extraction runs in a worker process: 1 GiB address space, 60 s, at most
  2 workers at the same time. An attachment has a 32 MiB decoded limit and
  its extracted text has a 2 Mi character limit. Serialized replacement
  parts, including notes and file names, have a shared 8 MiB limit. The proxy
  omits surplus file parts if a short note does not fit. Attachment requests
  have a bounded queue and can spend at most 5 s in total waiting for a slot
  before decode. Files that cannot get a slot become notes. A client that
  disconnects cancels its request and any running worker.
- The cache holds extracted PDF text with a SHA-256 key: a 16 MiB budget
  for the retained strings, keys and per-entry allowance, and at most 512
  entries. It does not hold uploads or failed results.
- The 400 log line has the client address, the route (a known path, else
  `other`), the error type from the upstream reply (a known label, else `-`),
  and the roles and part types of the request before the rewrite. Only known
  role and type names appear. The build of 2026-11-12 also logs the upstream
  message and the file name.
- Above 4 MiB, the proxy scans JSON structure without decoding video
  strings. It removes unsupported top-level fields by copying only the
  unchanged bytes around them. Large requests without `file` parts keep
  the 512 MiB body limit. Requests with `file` parts must fit within 64 MiB
  to enter the full JSON rewrite. Requests above that limit get HTTP 413.
  For large requests that do not need a full rewrite, the 400 log shows
  `shape: large`.
- A data URL must end its header with `;base64`. The proxy decodes percent
  escapes once before validating the base64. A declared media type
  determines how the file is read; the `%PDF` signature applies only to
  bare base64 or a generic media type.

Deploy on the head from a checkout of the intended PR revision. The command
builds from a new directory, tests the exact image ID, checks the rollback
tag, then promotes that ID. A failure before restart leaves the live
container running. A restart stops requests in progress. Before the first
deploy, verify that the running container is the 2026-11-12 build. Record
its image ID with `docker container inspect --format '{{.Image}}' glm-proxy`.
Use that same ID on retries.

```bash
(
  set -eu
  repo=/absolute/path/to/ai-stuff
  original=sha256:REPLACE_WITH_ORIGINAL_IMAGE_ID
  src="$repo/configs/dgx-spark/receipts/glm-proxy-pdf-2026-11-12"
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  mkdir "$work/build" "$work/tests"
  cp "$src"/{proxy.py,request_scan.py,Dockerfile} "$work/build/"
  cp "$src"/{test_proxy.py,test_large_request.py} "$work/tests/"

  docker build --iidfile "$work/image-id" -t glm-proxy:candidate "$work/build"
  candidate=$(cat "$work/image-id")
  docker run --rm --network host --entrypoint python3 -e PYTHONPATH=/ \
    -v "$work/tests:/tests:ro" "$candidate" -m unittest discover -s /tests

  rollback=glm-proxy:pre-2026-11-21
  saved=$(docker image ls --no-trunc --quiet --filter "reference=$rollback")
  if [ -z "$saved" ]; then
    docker tag "$original" "$rollback"
  fi
  test "$original" != "$candidate"
  test "$(docker image inspect --format '{{.Id}}' "$rollback")" = "$original"
  docker tag "$candidate" glm-proxy:latest
  test "$(docker image inspect --format '{{.Id}}' glm-proxy:latest)" = "$candidate"
  "$HOME/glm-proxy/run.sh" 8888 http://10.10.0.2:8888
  docker logs --tail 20 glm-proxy
)
```

The command creates the rollback tag only if it is absent. If the tag
exists but points to a different image, the command stops before promotion.

Then send a real PDF from ZCode, on the first turn and on a later turn.
Rollback: `docker tag glm-proxy:pre-2026-11-21 glm-proxy:latest && ~/glm-proxy/run.sh 8888 http://10.10.0.2:8888`
(to the build before PDF support: the tag `glm-proxy:pre-2026-11-12`). Make
sure that the tag exists (`docker images glm-proxy`) before you rely on it.

```bash
~/glm-proxy/run.sh 8888 http://10.10.0.2:8888   # (re)start the proxy
docker logs glm-proxy
```

Visible differences that remain: tool-call ids are `call_…` instead of
`chatcmpl-tool-…`, tool arguments are compact JSON, `/health` returns
TensorFold's JSON (still HTTP 200), `logprobs` / penalties / `n` are
accepted and ignored, no `/v1/messages`.

## Operations

```bash
~/glm-proxy/cutover.sh status       # containers on head + gn100, health both sides
~/glm-proxy/cutover.sh tensorfold   # stop vLLM TP3 → start TensorFold on gn100+gx10 → proxy on head :8888
ssh dgx@10.10.0.2 'cd ~/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold && ./start.sh restart'   # MAX_TOKENS comes from local.sh
ssh dgx@10.10.0.2 docker logs -f glm53-flash-tf        # rank 0; rank 1: ssh dgx@10.10.2.2 docker logs -f glm53-flash-tf
```

**Before a vLLM rollback**, check the TP=3 image ID on the head, gn100 and gx10. The last check found the image missing on gx10. Restore the matching image there and confirm that the launcher revision and configuration match a tested combination. The newer launcher with the old image is untested. Keep the live lane serving until both checks pass. See the [image ID and launcher revisions](glm-5.3-flash-exl3.md).

Then stop DeepSeek on both nodes first (`./stop.sh` on gn100, see the [DeepSeek runbook](deepseek-v4.1-flash-1214-tensorfold.md#operate)). The cutover script does not stop it.

Only then run `~/glm-proxy/cutover.sh vllm`. It removes the proxy and stops TensorFold before starting vLLM with image building and pulling disabled. A failed start leaves port 8888 unavailable.

Recipe upgrade (what every entry in the upgrade log did; ~5 min outage):

```bash
ssh dgx@10.10.0.2
cd ~/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold
cp scripts/local.sh ~/tf-logs/local.sh.<old>.bak && git pull --ff-only   # local.sh is untracked, git leaves it alone
./scripts/prepare.sh 2>&1 | tee ~/tf-logs/prepare-<new>.log             # pulls the pinned image to both ranks, service stays up
./start.sh restart   2>&1 | tee ~/tf-logs/start-<new>.log               # stop both ranks, start, smoke through both
# then via the head proxy: health, think (key renamed), no-think, tool call, image; needle; tool-eval no-think
```

`scripts/prepare.sh` (image pull, pinned downloads, rsync to the worker) is
safe to run while another stack serves; it was run with
`RSYNC_OPTS=--bwlimit=300m` so the 176 GB copy over the ring link did not
disturb the live NCCL ring. `start.sh` needs ~110 GiB free on both ranks,
so the vLLM lane must be stopped first; `restart` refuses on a typo before
stopping anything.

## Cutover log 2026-10-01

- 12:43 `prepare.sh` on gn100 (image already pulled on gn100, shipped to
  gx10; checkpoint re-pinned to `9eaebb7c`, 169 GB rsync to gx10 at
  300 MB/s). Done 13:25.
- 14:11 vLLM TP=3 stopped (`stop.sh`). 14:11–14:16 TensorFold boot incl.
  kernel compile, smoke through both ranks, proxy up, head `:8888` 200.
- 14:17 smoke via head and Tailscale: models id, think reply with the key
  renamed (JSON + 20 stream deltas), no-think "pong" 2 tok, tool call,
  image "Red.". Decode prose 60.1 / code 76.1 tok/s, TTFT 0.15 s (ad-hoc,
  stream outputs not kept).
- 14:20 needle 194,851 tok: prefill 121.4 s, correct.
- 14:24–17:55 benchmark gate (see report): 88/83 no-think, 91/73 think,
  50/52 · 20/22 · 19/23. Adopted.

## Upgrade log

Receipts for everything below:
[`receipts/glm53-tensorfold-33b50fd-2026-10-07/`](receipts/glm53-tensorfold-33b50fd-2026-10-07/)
(v1.5–v1.8) and
[`receipts/glm53-tensorfold-549fdc5-2026-10-08/`](receipts/glm53-tensorfold-549fdc5-2026-10-08/)
(v1.10) and
[`receipts/glm53-tensorfold-3fd60df-2026-10-12/`](receipts/glm53-tensorfold-3fd60df-2026-10-12/)
(`3fd60df`) and
[`receipts/glm53-tensorfold-bf5f945-2026-10-27/`](receipts/glm53-tensorfold-bf5f945-2026-10-27/)
(`bf5f945`)
(prepare/start logs, boot keylines, gate scripts with logs, tool-eval
reports, VulcanBench suite JSONs, prefill ladders, decode receipt). Every
gate ran on gn100 against the head proxy `10.10.0.1:8888`, the real client
path, with the commands of the ed026ef report. "Short gate" = needle +
tool-eval full and Hard Mode with thinking off.

- **2026-10-03 19:29–19:34** recipe v1.5 (`1576746`), engine only: TR3
  checkpoint kept by pinning `MODEL_ID` / `MODEL_REVISION` in `local.sh`.
  Short gate: needle correct (prefill 123.3 s), tool-eval **88 / 83**,
  identical to ed026ef. Pool 2,344,960 tokens. Proxy learned to drop
  `logprobs` / `n`.
- **2026-10-04 01:43–01:46** the recipe's default checkpoint
  `GLM-5.3-Flash-EXL3-4bpw-TensorFold` @ `078455ff` (ungated, 164 GiB, ~80 min
  download over gn100's WiFi, ~10 min copy to gx10). Short gate: needle
  correct (117.6 s), tool-eval **91 / 83** (59 pass / 8 partial / 2 fail and
  11 / 3 / 1).
- **2026-10-04 19:17–22:33** full gate on that checkpoint: thinking on
  **90 / 87** (was 91 / 73 on TR3), VulcanBench c1 default budgets **50/52 ·
  17/22 · 19/23** (TR3: 50/52 · 20/22 · 19/23). Carbyne was the only move,
  so it was rerun: a seedless rerun replays (17/22 again, same misses —
  TensorFold derives the sampler key from the prompt), seeds 101 / 202 / 303
  gave 18 / 20 / 17. Four draws 17–20, mean 18.0; `publish-lock` fails in
  every GLM run on record, `floordiv-bucket` in every run of this
  checkpoint. The TR3 20/22 was a single seedless draw, so "TR3 is better on
  carbyne" is unproven. Kept.
- **2026-10-05 10:19–13:23** prefill ladders (3 fresh prompts per size,
  server-side `prefill_s`, direct to gn100): new checkpoint 1,913 · 1,921 ·
  1,777 · 1,661 tok/s at ~7.9k · 31k · 126k · 195k tokens; TR3 on the same
  engine (round trip, user-approved) 1,911 · 1,920 · 1,776 · 1,662. The
  checkpoint does not change prefill speed; earlier needle gaps (117–123 s)
  were single runs, and the first long prefill after a boot on a new image
  runs ~4 % slow.
- **2026-10-05 14:10–14:15** recipe v1.7 (`eba1a32`, 75 patches; v1.6 +
  v1.7 content: shared-prefix copy, compact-before-evict, queued-request
  cancellation, `<|assistant|>` ends a reply, twin RoCE rails; the abliterated
  checkpoint option not used). Short gate: needle correct, tool-eval
  **91 / 83** with the identical pass/partial/fail breakdown; ladder 1,905 ·
  1,908 · 1,767 · 1,656 (unchanged within 0.7 %).
- **2026-10-07 14:44–14:49** recipe v1.8 (`33b50fd`, 82 patches, published
  image pulled by digest to both ranks in under a minute). Taken for two
  fixes: `0078` (a fresh conversation after a long one made both ranks die
  with `NV_ERR_NO_MEMORY`) and `0077` (a new run of an agent re-read its
  whole system prompt once the kept-state cap was full: first token 14 → 40 s
  on 42–49k-token prompts upstream). Also in: picture cache (on by default),
  quoted media markers, 429 + `Retry-After` for every capacity refusal, the
  `TF_GLM_MAX_QUEUED` admission cap (left unset), delivery abort on client
  disconnect. Pool 2,244,608 tokens. Smoke via the head proxy: health 200,
  think reply with the key renamed, no-think "pong" 2 tok, tool call
  `get_weather({"city":"Madrid"})`, image "Red" (33 prompt tok). Gate: needle
  correct (194,851 tok, prefill 119.5 s), tool-eval **91 / 83** with the identical 59 / 8 / 2 and 11 / 3 / 1 breakdown as the 10-04 stock gate and v1.7 (reports `…_04673e1c.md`, `…_8751f8b7.md`). Decode
  receipt below.
- **2026-10-08 11:58–12:03** recipe v1.10 (`549fdc5`, 96 patches; v1.9 +
  v1.9.1 + v1.10 content, image `v0.6.0-a1897d591f70` pulled by digest to
  both ranks). Taken as stock policy, not for a live problem. On by default:
  long-context kernel fixes `0085` / `0086` (bit-identical, faster past
  ~35k), chunked request bodies (`0094`), 429 before the 200 for streamed
  requests at saturation (`0095`), Responses `include` accepted (`0093`),
  the Anthropic Messages API `/v1/messages` (`0084`), `NUCLEUS_UNION=1`
  (same draws per upstream's CHANGELOG and `tools/test_nucleus_union.py`,
  not re-verified here; sampled and greedy already decoded at the same
  50.2 tok/s here before the upgrade, so no speed change expected), the launcher's
  second-rail probe (kept both rails: `roceP2p1s0f0 <-> roceP2p1s0f1`,
  `10.10.5.1 <-> 10.10.5.2`, MTU 1500), and a stricter start smoke test.
  Left off (defaults): `TF_GLM_EFFORT_TAIL`, `SPILL_GIB`,
  `TF_GLM_CACHE_SHARE_PCT`, `TF_GLM_KEPT_BYTES_GIB`, `TF_GLM_KEEP_PER_CHAT`,
  `TF_GLM_LOOP_GUARD`, `TF_GLM_EXL3_DEC_ORDER`, `DISPLAY_KV_BACKEND=dispram`.
  `local.sh` unchanged (`KV_POOL_GIB=11`, `MAX_TOKENS=65536`). Pool
  2,344,960 tokens (back to the v1.5–v1.7 figure). Smoke via the head proxy:
  health 200, think reply with the key renamed, no-think "pong" 2 tok, tool
  call `get_weather({"city":"Madrid"})`, image "Red." (33 prompt tok),
  `/v1/messages` "pong" through the proxy unchanged (transcript:
  `smoke-v1.10-head-proxy.txt` in the receipts). Gate: needle correct
  (194,851 tok, prefill 110.7 s, was 119.5 s on v1.8), tool-eval **91 / 83**
  with the identical 59 / 8 / 2 and 11 / 3 / 1 breakdown and the same status
  on every test case as v1.8 (reports `…_4a73275f.md`, `…_5b4ac369.md`).
  Replies byte-identical where re-measured: all 69 `final_answer` blocks and
  175 assistant turns of the thinking-off tool-eval run equal v1.8's.
  Thinking-on and VulcanBench not re-run, assumed unchanged: the new
  opt-ins are off and the always-on kernel patches `0085` / `0086` are
  upstream-certified bit-identical; `NUCLEUS_UNION=1` is the one untested
  sampling-path change.
- **2026-10-12 10:40–10:49** recipe main `3fd60df` (v1.10 + patches `0098`–`0108`,
  107 patches, image `v0.6.0-e66c657a433d` pulled by digest to both ranks;
  no tagged release yet, upstream calls the train "v1.11pre"). Taken as
  stock policy, not for a live problem. New patches are kernel and launcher
  work: mmap uploads, GIL-free tokenize, draft pre-launch, prompt select
  floor, prompt matmul tile, qmm decode without clusters, seg-attention TP=3
  tiles, prompt scores / sparse one-pass / seg chunks on CUDA, decode
  indexer. `local.sh` unchanged (`KV_POOL_GIB=11`, `MAX_TOKENS=65536`). Pool
  2,344,960 tokens, rank 0 loaded in 400.8 s. Short gate via the head proxy:
  needle correct (194,851 tok, prefill 107.4 s, was 110.7 s on v1.10; not a
  speedup, the first long prefill after a boot on a new image varies by
  ~4 %, see §5 of the tool-eval report), tool-eval **91 / 83** with the same 70 PASS / 11 PARTIAL / 3 FAIL status on
  every test case as v1.10 (reports `…_c776c77e.md`, `…_ef03ce21.md`). No
  separate smoke transcript this time; the needle and tool-eval runs went
  through the proxy. Thinking-on and VulcanBench not re-run, assumed
  unchanged (no new opt-ins taken).
- **2026-10-27 16:55–17:02 GMT** recipe main `bf5f945` (2026-10-25, v1.10 +
  patches `0098`–`0129`, 123 patches, image `v0.6.0-789e8f3bdfa2` pulled by
  digest to both ranks; still no tagged release). Taken for the tool-call
  parsing patches, which are on by default and change replies by design:
  `0114` a reply that mentions `<tool_call>` as text before its real call is
  parsed as a call (upstream: 15/30 → 30/30 on prompts about the tag),
  `0115` a call to an unoffered tool is logged, `0116` quoted `<think>` /
  `<tool_call>` / `<|user|>` in a request stay text, `0117` reply markup is
  read at its marker tokens. Also on by default: `0121` kept-reasoning
  restore linear in conversation length (was quadratic, GIL held), `0111`
  SSE `: keepalive` comment every 15 s on idle streams (passes through the
  proxy unchanged), `0122` start-up budget counts parked pages, `0118`
  `/health` `ok: false` on a broken engine (the "ranks out of step" state
  of 2026-10-19/22 is now visible), picture budget `MAX_IMAGES x
  IMAGE_TOKENS` = 102,400. Opt-ins left off: KV sharding `0129`
  (`TF_GLM_KV_SHARD`), spill tier `0128`, `PREFIX_WAIT`,
  `TF_GLM_EXIT_ON_BROKEN`. `prepare.sh` now checks the NVIDIA CDI spec
  (issue #150; no warning, the 2026-10-22 fix on gn100 holds). `local.sh`
  unchanged. First start rebuilt 11 CUDA extensions, rank 0 loaded in
  390.3 s, no Triton fallback lines, pool 2,344,960 tokens. Smoke via the
  head proxy: `reasoning` key renamed in JSON and in 102 stream deltas,
  thinking-off "pong" in 2 tokens, tool call, and a prompt that quotes
  `<tool_call>` before asking for a real call returns the call (the `0114`
  case). Gate via the head proxy (`glm-tf-bf5f945-gate.sh`): needle correct
  (194,851 tok, prefill 105.6 s), tool-eval thinking off **91 / 83** with
  the same status on every test case as `3fd60df` (reports `…_b709e070.md`,
  `…_3136ec74.md`); thinking on (effort high, `max_tokens` 32768), rerun
  because replies may differ: full **91** (2026-10-04: 90; six cases moved,
  four up and two down, `…_f01ebea7.md`), Hard Mode **70** with seed 42
  (`…_66fac7b8.md`; 2026-10-04: 87, 2026-10-01: 73) and **80** with seed 43
  (`glm-tf-bf5f945-hard-think-seed43.log.txt`). The seed-42 misses are model
  judgment, not parsing: TC-75 asked for the date instead of calling
  `search_rooms` (fails on both seeds), TC-80 emitted and parsed its calls
  but reasoned itself into "Friday is today" (passes on seed 43), TC-72
  partial on seed 42 only. On `bf5f945` Hard Mode with thinking on is
  70–80 over two seeds. The earlier 73 (`ed026ef`, TR3) and 87 (v1.5,
  stock) come from other configurations, so they do not measure this
  cell's noise; the gap from the 2026-10-04 87 is unresolved (sampling,
  model judgment or the changed parsing). The leaderboard keeps the
  2026-10-04 87 as the historical best default-budget draw. VulcanBench
  not re-run. Rollback: `git checkout 3fd60df` + `./start.sh restart
  --max-tokens 65536` (image `e66c657a433d` still on both nodes).

## Measured performance

| Metric | Value | Source |
|---|---|---|
| Decode, 1 stream, prose / code (v1.8) | 50–54 / 74–88 tok/s (3 runs each) | `glm-tf-decode.py` via the proxy, temp 0, no-think, `max_tokens` 400; prompts recorded in `glm-tf-v18-decode-2026-10-07.txt` (prose 400 tok, code 217 tok; first code run 74, then 88 twice) |
| TTFT, short prompt (v1.8) | 0.16–0.22 s | same |
| Prefill ladder (v1.7, stock checkpoint) | 1,905 · 1,908 · 1,767 · 1,656 tok/s at 7.9k · 31k · 126k · 195k tok | `prefill-ladder.py`, 3 fresh prompts per size, direct to gn100; v1.5 and TR3 within 0.7 % |
| Prefill, 195k needle (v1.8, first long prefill after boot) | 1,631 tok/s (119.5 s) | `tools/needle.py`; ed026ef 121.4 s |
| Prefill, 195k needle (v1.10, first long prefill after boot) | 1,762 tok/s (110.7 s) | `tools/needle.py`, `glm-tf-v110-gate.log.txt` in the 549fdc5 receipts; single run, patch `0086` speeds up long cold prefill |
| Prefill, 195k needle (`3fd60df`, first long prefill after boot) | 1,814 tok/s (107.4 s) | `tools/needle.py`, `glm-tf-3fd60df-gate.log.txt` in the 3fd60df receipts; single run, within the ~4 % first-prefill spread of v1.10, not a speedup |
| Prefill, 195k needle (`bf5f945`, first long prefill after boot) | 1,845 tok/s (105.6 s) | `tools/needle.py`, `glm-tf-bf5f945-gate.log.txt` in the bf5f945 receipts; single run, same caveat |
| Decode, ed026ef (2026-10-01, ad-hoc) | 60.1 / 76.1 tok/s | 14:17 smoke, prompts and outputs not kept; the prose prompt differed from today's, so not comparable |
| Recipe README (same clocks) | prose 60.4 / structured 114.7 at c1; 108.8 / 227.9 aggregate at c4; prefill 1,950 → 1,640 tok/s (8k → 262k) | upstream, not reproduced here |
| vLLM TP=3 (for reference) | prefill ~1,790 tok/s 8k–256k; decode never benchmarked by us | [glm-5.3-flash-exl3.md](glm-5.3-flash-exl3.md) |

Not yet measured here: c4 decode, the 1M needle, the exact
(`DENSE=bf16 KV=bf16`) mode, a thinking-off VulcanBench row, VulcanBench
on v1.7–v1.10, `3fd60df` and `bf5f945` (last measured on v1.5,
2026-10-04; assumed unchanged; see the upgrade log). Thinking-on tool-eval
was re-measured on `bf5f945` (91 full, Hard Mode 70 / 80 on two seeds).

## Client notes

Same as the vLLM lane: model id `GLM-5.3-Flash-EXL3`, thinking on by default,
`"chat_template_kwargs": {"enable_thinking": false}` or
`"reasoning_effort": "none"` turns it off per request, reasoning streams in
`reasoning` (via the proxy), temperature 1.0 / top_p 0.95 defaults. New:
`reasoning_effort` `low` / `high` / `max` is honoured; `/v1/responses`,
`/tokenize`, `/detokenize` and Prometheus `/metrics` exist on gn100 and pass
through the proxy. Since v1.10 (2026-10-08) the Anthropic Messages API
`/v1/messages` (and `/v1/messages/count_tokens`) is served too and passes
through the proxy unchanged (smoke: "pong" with `stop_reason: end_turn`);
Claude Code and the Anthropic SDKs can point at `:8888` directly.

## Caveats / open items

- Upstream ships a release every few days (v1.4 → v1.10 in a week, then
  `3fd60df` four days later, `bf5f945` two weeks after that). Pins
  mean nothing changes until we pull; each pull so far was a short gate and
  a ~5 min outage. Check `git diff HEAD..origin/main -- scripts/config.sh
  CHANGELOG.md` before pulling.
- Lossy defaults (`DENSE=q4`, `KV=fp8`); quality gate passed anyway.
- The TR3 checkpoint (176 GB) is still on gn100 for rollback; gx10 only
  has the stock one (605 GB free there).
- The leaderboard row mixes boots: tool-eval 91 (think-on, ed026ef) /
  87 (think-on Hard Mode, 2026-10-04) and carbyne 20/22 (ed026ef); the
  stock checkpoint scored 17–20 on carbyne across four draws.
- Host memory floor on the ranks is ~6–10 GiB; nothing else may run on
  gn100/gx10 GPUs. The Qwen single-Spark lane on gx10 is therefore retired
  from that node (the head is the place for it now).
- The head's NFS exporter (`glm53-nfs`) and the vLLM TP=3 image stay for
  rollback; retire both once this lane has a few weeks of soak.
- `.env.tp3` and the vLLM repo on the head are untouched.
