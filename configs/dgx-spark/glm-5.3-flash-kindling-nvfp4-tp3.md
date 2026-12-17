# GLM-5.3-Flash NVFP4 on 3x DGX Spark with kindling TP=3 (trial, 2026-10-23)

**Status: TRIALLED 2026-10-23 and ROLLED BACK the same day.** The stack ran
from 18:08 to 19:06 BST on all three Sparks (head + gn100 + gx10) and was
gated with the same harness, seeds and flags as the
[TensorFold lane](glm-5.3-flash-exl3-tensorfold.md). It is faster (1.5–1.9x
cold prefill depending on context length, 1.3–1.6x code decode) and scores
lower on tool-eval-bench (88 / 80 at full reasoning vs TensorFold 90 / 87
thinking on, single runs each; see the variance note under Results). GLM is back
on TensorFold TP=2 (gn100 + gx10) and Qwen3.8 on the head.

Receipts: [`receipts/glm53-kindling-nvfp4-tp3-2026-10-23/`](receipts/glm53-kindling-nvfp4-tp3-2026-10-23/).

## What was run

The recipe is [strusty's three-node kindling recipe for DGX OS](https://github.com/strusty/GLM-5.3-Flash-NVFP4-3x-DGX-Sparks-kindling-DGXOS)
at `ee5c7c3` (v1.1). It pins [kindling](https://github.com/kindlingai/glm-5.3-flash-gx10)
at `a3c3a1d`, applies two patches (`0001-copy-kv-blocks-skip-draft-pool`,
`0002-megamoe-route-no-expert-rows`), adds the `compose/triangle-dgxos.yaml`
overlay (ARX ring on the direct cables, DFlash2 k=7 with adaptive k,
21 CUDA-graph sizes, `glm47_repair` tool parser, default reasoning effort
low) and launches with `scripts/start.sh`.

| Item | Value |
|---|---|
| Target | `nvidia/GLM-5.3-Flash-NVFP4` (33 shards, 190 GiB), padded for TP=3 by `experimental/tp3/make_padded.py` (heads 64 → 66, MoE intermediate 2048 → 2304, vocab 154880 → 154944) |
| Drafter | `incoai/GLM-5.3-Flash-DFlash2` (CC BY-NC-ND 4.0), padded 32/8 → 36/9 heads. The padded copy is a derivative for private evaluation on these boxes only; do not share it |
| Image | `spark-glm53:v9` (`24e9750ee46b`, 23.8 GB), built on the head from kindling `image/Dockerfile` on base `mmastrac/vllm-openai@sha256:ac8b63cdb18294ab4b9efa4a2f0a4474896fbaf9d48700512f8f2082b548c2c0` (see departures) |
| Control plane | mentat 0.17.1 daemons on every box, node identity = Wi-Fi LAN address (head 192.168.1.120, gx10 .164, gn100 .175), `MENTAT_ISLAND_PLACEMENT=off`, `HEAD_HOST=192.168.1.120`, `ROLE` pinned |
| Fabric | the existing 3-cable ring (`ring-cluster.md`), MTU 1500, IPv6 link-locals left on, GID index 3 |
| Ranks | head = rank 0 (API `:8888`), gx10 = rank 1, gn100 = rank 2 (mentat orders workers by LAN address) |
| Serve config | `MAX_MODEL_LEN=262144`, `KV_CACHE_MEMORY=16 GiB` per rank, `KV_CACHE_DTYPE=fp8_e4m3`, `MAX_NUM_SEQS=64`, `SERVED_NAME=GLM-5.3-Flash-EXL3` (so the existing harness scripts run unchanged) |
| KV pool | 2,422,463 tokens (9.24 concurrent 262k requests) |
| Boot | first boot ~10 min to API (349 s model load incl. a 67 GiB weight snapshot per rank), smoketest 8/8 |

### Departures from the pinned recipe

- **Base image.** The pinned `vllm/vllm-openai:nightly-ddd6fbca…` tag has
  expired on Docker Hub. The build used the kindling author's mirror
  `mmastrac/vllm-openai:nightly-ddd6fbca148a867aad1fcab7ec72f582b9977db4`, as
  kindling `main` now does, resolved by the build to digest
  `sha256:ac8b63cdb18294ab4b9efa4a2f0a4474896fbaf9d48700512f8f2082b548c2c0`
  (arm64, pushed 2026-10-19; the same digest Docker Hub serves for the tag on
  2026-10-24). Check that it is the right vLLM commit: inside the image
  `pip show vllm` reports `0.30.1rc1.dev193+gddd6fbca1`, which embeds commit
  `ddd6fbca1`. A retry should pull by that digest, not by tag.
- **Stock 4K kernel, no dispram.** Strusty measured on the 64K kernel with
  dispram (18 GiB KV pin). Here: `6.17.0-1026-nvidia`, no dispram, 16 GiB pin
  as the README advises for that case.
- **Weights under `/home/dgx/models`** on every box (not `/srv/models`),
  via `scripts/local.sh`.
- **GB10 clock cap** (2200 MHz, `gb10-clock-cap.service`) is applied on all
  three boxes, gx10 included (checked 2026-10-24: service enabled, SM clock
  2177–2190 MHz under load on each). Same condition as every TensorFold
  measurement, so the speed comparison is like for like.
- **Padded weights, parity not checked.** TP=3 needs the padded copy (heads
  64 → 66, MoE intermediate 2048 → 2304, vocab 154880 → 154944). The padding
  is meant to be output-neutral, but no same-prompt parity probe against the
  unpadded weights or the TP=2 lane was run; kindling's `smoketest/run.sh`
  (8/8) is the only functional check. The attribution of the quality gap to
  the reasoning budget alone is therefore unverified.
- **Wi-Fi control plane.** All three boxes reach each other only over Wi-Fi
  (192.168.1.x) and the ring. Ray/mentat use Wi-Fi, NCCL and ARX use the ring.

## Results

All numbers: head `:8888`, client on gn100, one request at a time, same
seeds and flags as the TensorFold gates. The TensorFold column pools
receipted numbers from several builds of the lane, so each cell names its
build; see [glm-5.3-flash-exl3-tensorfold.md](glm-5.3-flash-exl3-tensorfold.md)
and its receipts. The build live on 2026-10-23 was `3fd60df`. No single
TensorFold build was re-run for this comparison.

| Measure | kindling NVFP4 TP=3 | TensorFold EXL3 TP=2 |
|---|---|---|
| Needle, 194,851 tok | correct, 75.0 s client wall (prefill + the short answer + network) | correct, server-side prefill only: 107.4 s on `3fd60df` (the live build), 110.7 s v1.10, 119.5 s v1.8, 121.4 s ed026ef (build spread, one run each) |
| Decode prose / code, 1 stream, temp 0, no-think | 61.0–61.1 / 113–121 tok/s (3 runs) | 50–54 / 74–88 tok/s (v1.8, 3 runs) |
| Cold prefill 7.9k · 31k · 126k · 195k tok (3 fresh prompts each) | 2,860–2,980 · 3,340–3,360 · 2,840–3,330 · 2,880–3,230 tok/s (client TTFT) | 1,905 · 1,908 · 1,767 · 1,656 tok/s (server `prefill_s`; v1.7, unchanged within 0.7 % on v1.8) |
| tool-eval full / Hard Mode, `--no-think` | 87 / 67 (= Reasoning Effort Low) | 91 / 83 (identical per test on v1.7, v1.8, v1.10 and `3fd60df`) |
| tool-eval full / Hard Mode, default | 89 / 73 (overlay default = Low) | — |
| tool-eval full / Hard Mode, `reasoning_effort=max` | **88 / 80** | **90 / 87** (thinking on, one gate on 2026-10-04 on the stock 4bpw checkpoint before v1.7; not re-run on later builds; reports in the receipts) |

Hard Mode per test: TensorFold thinking-on 87 has four partials (TC-74,
76, 83, 84). Kindling at max has the same four partials plus a fail on
TC-75 (asked for a missing parameter → guessed). At low effort it instead
fails TC-72 (cascading error recovery) and TC-80 (transactional rollback).
Full suite at max: fails TC-33, 34, 43, 61, 68; TensorFold's thinking-on
runs (90 on 2026-10-04; 91 on 2026-10-01 on the TR3 checkpoint, not comparable
otherwise) fail TC-34, 43, 61.

Notes:

- **Single runs, noise floor.** Every tool-eval cell is one run at
  temperature 1.0, seed 42. The two kindling rows at Reasoning Effort Low
  (`--no-think` and the overlay default render the same prompt) differ by
  2 points on the full set and 6 on Hard Mode, which is the run-to-run spread
  seen here. On the TensorFold side, thinking on was gated once on this
  checkpoint (90 / 87, 2026-10-04), so its spread is unknown; no-think scored
  91 / 83 with identical per-test results across four builds. The 2-point
  full-set gap and the 7-point Hard Mode gap are both within or close to the
  kindling spread and should be read as "lower, size uncertain" until a
  repeat run. No repeat was made: kindling was torn down the same day and
  gx10's copy of the weights was deleted on 2026-10-24.
- Needle times are not the same metric: kindling is measured at the client
  (wall time to the full answer), TensorFold at the server (`prefill_s`).
  The difference favours TensorFold, so the direction of the gap holds.
- kindling's "thinking off" is `Reasoning Effort: Low` through its chat
  template, the model still thinks briefly. `enable_thinking=false` and the
  overlay default both land on Low; only `reasoning_effort=max` gives the
  full thinking that TensorFold "thinking on" means. Probe on a planning
  prompt: low 62 reasoning chars, high 117, max 8,216.
- Prefill here is client-side time to first token (includes one decode
  step), TensorFold's figure is server-side. The difference is a few
  hundred ms on a 60 s prefill.
- Code decode swings ±15–30 % run to run per strusty's README; the three
  runs here were 113 / 121 / 121.
- Not measured: VulcanBench, concurrent-stream throughput, the 64K kernel,
  dispram, `SPEC_METHOD=mtp`.

## Verdict

Roll back. The speed gain is real and large on prefill, and the agentic
suite is lower at equal reasoning budget: 2 points on the full set and 7 on
Hard Mode, both single runs and both within or close to the single-run noise
seen on the kindling side, so the size is uncertain. Running GLM on three
Sparks also takes the head away from Qwen3.8. A repeat of the max run would
settle the Hard Mode gap; it costs a re-stage of gx10 over the ring and about
an hour of downtime. Keep the image, the padded weights (190 GiB + hardlinks per
box) and the recipe checkouts for a retry; a restart is `./scripts/start.sh`
in `~/strusty-glm53-triangle` after stopping Qwen and TensorFold (3–4 min
with the snapshots in place).

## Gotchas found

1. **ARX ring device order.** Boot 1 died with
   `arx_vllm.cu:552 ibv_modify_qp(...) failed: Connection timed out` on
   rank 0. strusty's `start.sh` derives `ARX_RING_PREV/NEXT_HCAS` from which
   worker mentat makes rank 1 and assumes that box is on the head's f0
   cable. Here mentat makes gx10 (lowest LAN address) rank 1, and gx10 hangs
   off the head's **f1** cable, so PREV/NEXT must be `f0 / f1` on every box.
   Fix: `WORKER1=gx10`, `WORKER2=gn100` in `scripts/local.sh`, and
   `ARX_RING_PREV_HCAS=rocep1s0f0,roceP2p1s0f0`,
   `ARX_RING_NEXT_HCAS=rocep1s0f1,roceP2p1s0f1` in every `compose/.env`.
   **This order is only as stable as the Wi-Fi addresses:** all three are
   DHCP leases (NetworkManager `ipv4.method auto`), so a lease change can swap
   the ranks and silently mirror the ring. `start.sh` reads WORKER2's NCCL
   rank line and swaps the HCA lists once if mirrored; check the `rank N
   nRanks 3` lines in the boot logs on every start. Durable fixes, not done:
   reserve the three leases on the access point, or pin the node identity
   (mentat has `MENTAT_NODE_IP`; untested here).
2. **gx10 RoCE GID index.** Two of gx10's ports had the IPv4 RoCE v2 GID at
   index 4 (index 3 empty). `sudo netplan apply` on gx10 put it back at 3
   (TensorFold was running on index 4 unnoticed).
3. **`hf download` 1.22 does not resume a killed run**: every restart opens a
   fresh `.incomplete` file. Never restart it; the stale partials cost
   ~60 GiB of extra Wi-Fi traffic here.
4. **Wi-Fi is the bottleneck for staging.** 190 GiB over the shared AP took
   ~2.5 h even split across the three radios; the ring then merged the
   shards at ~735 MB/s in minutes.
5. **Report path.** `tool-eval-bench` writes reports under the current
   directory (`~/runs/runs/2026/10/…` when started from `~/runs`).

## Timeline (BST)

| When | What |
|---|---|
| 14:4x–17:4x | image build (mirror base), 190 GiB download split 3 ways over Wi-Fi, ring merge, verification (44 files, 0 size mismatches on every box), padding |
| 17:52 | Qwen and TensorFold stopped, `netplan apply` on gx10 |
| 17:5x | boot 1 fails (ARX ring order) |
| 17:58–18:08 | boot 2: fabric check OK, 349 s load + snapshot, KV 2.42M, graphs, `READY`, smoke `PING`, smoketest 8/8 |
| 18:11–18:33 | gate: needle, decode, tool-eval no-think + default, prefill ladder |
| 18:35–18:54 | tool-eval at `reasoning_effort=max`, Hard Mode then full |
| 19:06–19:11 | kindling down on all three, TensorFold + proxy and Qwen restarted, health 200 on :8888 and :8889, smoke PONG; mentat daemons stopped |
