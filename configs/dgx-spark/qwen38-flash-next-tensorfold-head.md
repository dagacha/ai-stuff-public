# Qwen3.8-Flash-Next on one DGX Spark with TensorFold — live on the head since 2026-10-01

**Status:** lane LIVE on `spark-head` since 2026-10-01 18:08 BST, API on
**`:8889`**. Since 2026-10-24 13:09 BST the same container serves the
ThinkingCap-Qwen3.8-Flash-Next checkpoint (own MLX 4-bit conversion) with the
flags below; see
[qwen38-thinkingcap-mlx4-trial.md](qwen38-thinkingcap-mlx4-trial.md) for the
checkpoint, the gate and the rollback command. Since 2026-10-05 on recipe `4c0dea8` (TensorFold v0.6.1) with a
local image that adds structured output
([below](#local-image-structured-output)). Runs beside the GLM TensorFold lane
([glm-5.3-flash-exl3-tensorfold.md](glm-5.3-flash-exl3-tensorfold.md)), which
uses the other two Sparks and keeps the head's `:8888` through its proxy. The
earlier vLLM NVFP4 lane on `spark-indie`
([qwen38-flash-next-single-spark.md](qwen38-flash-next-single-spark.md)) stays
stopped.

## Original Vontra deployment

| | |
|---|---|
| Recipe | [MiaAI-Lab/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold](https://github.com/MiaAI-Lab/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold) @ `4c0dea8` (recipe 0.6.0; `a3aa898` until 2026-10-05), checkout `~/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold` |
| Engine | TensorFold v0.6.1 + patch `797af1d9df4d` (prebuilt GHCR image, local tag `tensorfold-qwen38:v0.6.1`), served from the local image `tensorfold-qwen38:v0.6.1-grammar` = that image + `xgrammar==0.2.8` |
| Checkpoint | `Vontra/Qwen3.8-Flash-Next-MLX-4bit-MTP` @ `dadefa80`, 106 GiB in `~/.cache/huggingface` on the head |
| Container | `qwen38-flash-next-tf`, `--network host` |
| Settings | recipe defaults: up to 5 streams × 262,144 tokens, int8 KV, n-gram tables on SSD, vision on, thinking on, temperature 1.0 / top_p 0.95 / top_k 20, `MAX_TOKENS` 32,768 for requests without `max_tokens` |
| Local changes | `.env`: `PORT=8889` (the recipe default 8888 is taken by `glm-proxy`) and `IMAGE=tensorfold-qwen38:v0.6.1-grammar` |
| Memory | startup estimate 85.39 GiB; stream caches grow on demand (4.47 GiB for one full window), startup reserve 2 GiB. ~30 GiB available on the head after load with idle streams |

The NVFP4 weights already on `spark-indie`
(`Mia-AiLab/Qwen3.8-Flash-Next-NVFP4`) are a different format and cannot be
used by this recipe; the MLX 4-bit checkpoint was downloaded fresh.

## Operate

For the current ThinkingCap checkpoint on port 8889, use `~/qwen38-thinkingcap/start.sh` and `~/qwen38-thinkingcap/stop.sh`. See the [ThinkingCap launcher and rollback](qwen38-thinkingcap-mlx4-trial.md). Both checkpoints use the same API model ID.

**Historical Vontra commands.** The generic recipe launcher below defaults to the previous Vontra checkpoint.

```bash
cd ~/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold
./start.sh            # first run: image pull + ~106 GiB download + kernel compile
./start.sh restart    # under a minute once the kernels are cached
./stop.sh
docker logs -f qwen38-flash-next-tf
curl -s http://127.0.0.1:8889/health
```

The recipe wants ~103 GiB available at start. Memory is no longer a fixed
pool: streams grow their caches as their context grows, and the recipe sets
TensorFold's startup reserve to its 2 GiB floor. The recipe measured 2.9 GiB
left on the host with five ~236k-token prompts at once; raise
`TENSORFOLD_MEMORY_RESERVE_GIB` (e.g. 6) in `.env` if the head will carry
that kind of load beside other work.

Rollback to the previous engine: `git checkout a3aa898`, remove the `IMAGE`
line from `.env`, `./start.sh restart` (the v0.3.6.3 image is still on the
head).

## Local image: structured output

On the stock v0.6.1 image any request with `response_format` gets HTTP 400,
`structured output needs xgrammar on the server` (the image is built without
TensorFold's `[grammar]` extra; recipe issue #18, open on 2026-10-05). The
v0.3.6.3 engine ignored the field. The head therefore serves a derived image:

```bash
# ~/tf-logs/qwen38-grammar.Dockerfile (copy in the receipts)
docker build -t tensorfold-qwen38:v0.6.1-grammar -f ~/tf-logs/qwen38-grammar.Dockerfile .
# .env: IMAGE=tensorfold-qwen38:v0.6.1-grammar
```

It is the stock image plus `xgrammar==0.2.8`, the version the extra asks for
(`xgrammar<0.3,>=0.2.8`); no tracked file in the recipe checkout is changed.

**After a pull that changes the patches or the TensorFold version**,
`start.sh` finds the patch hash differs, pulls the stock image and tags it
over the name in `IMAGE`, which silently drops xgrammar. After such a pull:
rebuild from the Dockerfile on the new stock tag, or remove the `IMAGE` line
if upstream ships the extra by then. Check with a `response_format` request.

## Clients

- Base URL `http://spark-head:8889/v1` (ring `10.10.0.1:8889`), model id
  `Qwen3.8-Flash-Next`, no API key.
- Reasoning comes back as **`reasoning_content`**, not `reasoning`; there is
  no renaming proxy in front of this lane. The GLM lane on `:8888` is the
  other way round: its proxy renames `reasoning_content` → `reasoning` in
  `message` and `delta` (see the GLM runbook), so a client pointed at both
  ports must not assume one spelling. pi-ai and dsh read `reasoning_content`,
  which makes this lane the one that needs no translation.
- Thinking counts against `max_tokens`; give requests a generous limit. A
  request without `max_tokens` gets 32,768 (4,096 before 2026-10-05).
- A top-level `reasoning_effort` is honoured since v0.6.1 (ignored before),
  as is `min_p`. Thinking is toggled with
  `chat_template_kwargs.enable_thinking`.
- `response_format` (JSON schema) works, through the local image above.
- New in v0.6.1: `/metrics` (Prometheus, vLLM metric names), `logprobs`,
  streamed tool-call arguments, and reuse of a shared system prompt across
  conversations. None of these were exercised here.

pi provider (`~/.pi/agent/models.json`, under `providers`):

```json
"spark_qwen": {
  "baseUrl": "http://spark-head:8889/v1",
  "api": "openai-completions",
  "apiKey": "none",
  "compat": {
    "supportsDeveloperRole": false,
    "supportsReasoningEffort": false,
    "supportsUsageInStreaming": true,
    "maxTokensField": "max_tokens",
    "thinkingFormat": "qwen-chat-template"
  },
  "models": [
    {
      "id": "Qwen3.8-Flash-Next",
      "name": "Qwen3.8 Flash Next (Tensorfold - 262K)",
      "reasoning": true,
      "input": ["text", "image"],
      "contextWindow": 262144,
      "maxTokens": 32768,
      "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 }
    }
  ]
}
```

The request shapes pi sends with this config were checked by hand with curl
(thinking on with replayed reasoning, thinking off, streaming usage,
developer role) on the v0.3.6.3 engine; they were not re-checked on v0.6.1,
and pi itself has not been run against the server.

## Verified

- 2026-10-01: recipe smoke test, `tools/toolcheck.py`, `tools/visioncheck.py`.
- 2026-10-02: tool-eval 86 / 83, VulcanBench v1 47/52 and carbyne 22/22; v3
  stopped at 8 of 23 ([report](../../benchmarks/tool-eval/report-single-dgx-spark-qwen38-flash-next-tensorfold-a3aa898.md),
  [receipts](receipts/qwen38-tensorfold-a3aa898-2026-10-02/)).
- 2026-10-05, recipe `4c0dea8` / TensorFold v0.6.1, local grammar image:
  `tools/toolcheck.py`, `tools/visioncheck.py`, `tools/needle.py` (194,893
  tokens, correct, prefill 96.9 s) and tool-eval **87 / 83**. On the stock
  image the same day: 83 / 83, the difference being the structured-output
  scenarios ([report §5](../../benchmarks/tool-eval/report-single-dgx-spark-qwen38-flash-next-tensorfold-a3aa898.md#5-re-gate-on-recipe-4c0dea8-tensorfold-v061-2026-10-05),
  [receipts](receipts/qwen38-tensorfold-4c0dea8-2026-10-05/)).
- Not run on v0.6.1: VulcanBench, `tools/bench.py`. The VulcanBench figures
  above are from the v0.3.6.3 engine.
