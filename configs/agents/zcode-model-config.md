# Zcode Model Configuration

**Status:** active — verified 2026-09-02

This document explains how models are configured in Zcode, based on reverse-engineering the `~/.zcode/v2/config.json` format.

## Configuration Files

| File | Purpose |
|------|---------|
| `~/.zcode/v2/config.json` | **Primary config** — defines providers, API keys, base URLs, and model metadata |
| `~/.zcode/v2/bots-model-cache.v2.json` | **Auto-generated cache** — Zcode rebuilds this from `config.json` + `credentials.json` |
| `~/.zcode/v2/credentials.json` | **Encrypted credentials** — OAuth tokens and JWTs (auto-managed) |
| `~/.zcode/v2/setting.json` | **User settings** — provider family domain, selected keys, etc. |

## Provider Config Format (`config.json`)

```json
{
  "provider": {
    "<provider-id>": {
      "name": "Display Name",
      "kind": "openai-compatible",    // or "anthropic"
      "options": {
        "apiKey": "your-api-key",
        "baseURL": "https://api.example.com/v1",
        "apiKeyRequired": true        // optional
      },
      "enabled": true,                // optional, defaults to true
      "source": "custom",             // "custom" for user-added, "builtin" for Zcode defaults
      "models": {
        "<model-id>": {
          "name": "Display Name",     // optional, defaults to model-id
          "limit": {
            "context": 1000000,       // context window in tokens
            "output": 64000           // max output tokens (optional)
          },
          "modalities": {
            "input": ["text", "image"],
            "output": ["text"]
          },
          "reasoning": {              // optional — for reasoning-capable models
            "enabled": true,
            "variants": ["enabled", "off"],
            "defaultVariant": "enabled"
          }
        }
      },
      "systemDisabledReason": "..."   // optional, for builtin providers
    }
  }
}
```

## Provider `kind` Values

| Kind | API Format | Endpoint |
|------|-----------|----------|
| `"anthropic"` | Anthropic Messages API | `POST /v1/messages` |
| `"openai-compatible"` | OpenAI Chat Completions API | `POST /v1/chat/completions` |

## Provider ID Conventions

- **Built-in providers** use `builtin:<name>` prefix (e.g., `builtin:zai-coding-plan`)
- **Custom providers** use a UUID as the key (e.g., `8b913815-5e36-4bec-b83c-58abab55f5cf`)

## Models Migrated from Pi Agent

The following providers and models were migrated from `~/.pi/agent/models.json` and `~/.pi/agent/extensions/gateway.ts`:

### Direct (Local) Providers — active

Only these providers serve a model today. Register only these in a harness.
Verified with `GET /v1/models` from the tailnet on 2026-10-07 (`msioffice`: 2026-12-16).

| Provider | Base URL | Models |
|----------|----------|--------|
| `msioffice` | `http://100.<tailscale-ip-1>:8100/v1` | Inkling 2 Mini pi-adapted (Basalt 0.8.0, vision, 262K, effort `high`; reasoning arrives as `reasoning_content`). Model id `inkling-2-mini-basalt`, production since 2026-11-23 ([lane report](../../benchmarks/lane-assessments/report-msi-inkling-2-mini-basalt.md)). **Use this id only:** Basalt 0.8.0 answers an unknown id with Inkling and gives no error. Check the served id with `GET /v1/models` |
| `dgx-spark` | `http://spark-head:8888/v1` | DeepSeek V4.1 Flash 1214 (TensorFold TP2 on gn100+gx10 behind the head `glm-proxy`, 1M context, vision, thinking on; reasoning arrives as `reasoning`; PDF attachments are converted to text by the proxy). Model id `DeepSeek-V4.1-Flash-1214`. Production since 2026-12-16, checked with `GET /v1/models` that day ([runbook](../dgx-spark/deepseek-v4.1-flash-1214-tensorfold.md)) |
| `spark_qwen` | `http://spark-head:8889/v1` | Qwen3.8-Flash-Next (TensorFold MLX 4-bit on the head, 262K, vision + thinking on; reasoning arrives as `reasoning_content`) |
| `macbookm1max` | `http://100.<tailscale-ip-2>:8080/v1` | MLX benchmark box, only up while the laptop is awake. Served on 2026-10-07: Gemma 4 26B-A4B (4-bit, bf16), Gemma 4 12B 8-bit, Qwen3.6-35B-A3B (4-bit, 8-bit), VibeThinker-3B |
| `bosgame` | `http://100.<tailscale-ip-4>:8081/v1` | Gemma-4-26B (Q4, 64K), Qwen3.6-35B-A3B MoE (262K). **Did not answer on 2026-10-07** — confirm the box is up before registering it |

### Direct (Local) Providers — retired or dormant (record only)

Do not register these. They are kept here so the history of what each
endpoint served stays in the repo.

| Provider | Base URL | Models | Status |
|----------|----------|--------|--------|
| `msioffice-gemma` | `http://100.<tailscale-ip-1>:8100/v1` | Gemma-4-31B (QAT Q4_K_XL, 108K, llama.cpp) | Dormant. `gemma.service` is disabled; the RTX 5090 fits one engine, so it only runs when production is stopped by hand ([runbook](../msi/gemma4-qat-llamacpp.md)) |
| `msioffice` (rollback lane) | `http://100.<tailscale-ip-1>:8100/v1` | ThinkingCap-Qwen3.8-27B EXL3 5.5bpw (exllamav3, MTP + vision, 262K, thinking on; reasoning arrives as `reasoning_content`, except when `max_tokens` cuts the reply mid-thought: then the unclosed thinking comes back as `content`). Model id `thinkingcap-qwen3.8-27b-exl3-5.5bpw`; the server also answers to the legacy ids `qwen3.8-27b-exl3-5.5bpw`, `qwen3.8-27b-nvfp4`, `qwen3.8-27b`, `qwen3.6-27b-nvfp4`. Clients must send `frequency_penalty: 0`. See the [lane report](../../benchmarks/lane-assessments/report-msi-thinkingcap-qwen3.8-27b.md) | Rollback lane (`qwen38-exl3.service`), production 2026-09-24 to 2026-11-23. Register it only while that lane runs |
| `msioffice` (earlier lanes) | `http://100.<tailscale-ip-1>:8100/v1` | Qwen3.6-27B AEON XS (vLLM NVFP4, 128K) → ThinkingCap-Qwen3.6-27B-NVFP4 (vLLM, 2026-07-22 .. 09-03) → Qwen3.8-27B EXL3 5.5bpw base (2026-09-03 .. 09-24) | Replaced. Qwen3.8-27B NVFP4 on vLLM (`qwen38.service`) stays installed as the rollback lane; the base EXL3 arm is the checkpoint rollback |
| `dgx-spark` (earlier lanes) | `http://spark-head:8888/v1` | DeepSeek V4 Flash DSpark (until 2026-09-07) → GLM-5.3-Flash-EXL3 on vLLM (09-07 → 10-01) → GLM-5.3-Flash-EXL3 on TensorFold (10-01 → 12-15) | Replaced. GLM on TensorFold is the rollback ([runbook](../dgx-spark/glm-5.3-flash-exl3-tensorfold.md)) |
| `spark_qwen` (earlier lane) | `http://spark-indie:8888/v1` | Qwen3.8-Flash-Next NVFP4 (vLLM TP=1) | Stopped 2026-09-15; the GB10 is now TensorFold rank 1 for GLM |

### Cloud Providers

| Provider | Base URL | Models |
|----------|----------|--------|
| `bailian-token-plan-personal` | `https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1` | Qwen3.8 Max Preview, Qwen3.7 Max, Qwen3.7 Plus, Qwen3.6 Plus, Qwen3.6 Flash |

### Gateway (via CLIProxyAPI at `127.0.0.1:8317`)

| Provider | Models |
|----------|--------|
| `cliproxy (Unified Gateway)` | Gemini 3 Flash, Gemini 3 Flash Agent, Gemini 3.5 Flash Low, Gemini 3.1 Pro Low, Gemini Pro Agent, Gemini 3.1 Flash Image, Claude Sonnet 4.6, Claude Opus 4.8, Claude Opus Max, Claude Fable 5, GPT-5.5, GPT-5.4, GPT-5.4 Mini, GPT-OSS 120B Medium, GPT-5.3 Codex Spark, GLM-5.1, Qwen-3.6-27B |

## Adding a New Model

1. Add a provider entry in `config.json` under `"provider"` with a UUID key
2. Set `"kind"` to `"openai-compatible"` (for OpenAI API) or `"anthropic"` (for Anthropic Messages API)
3. Add model entries under `"models"` with context window, modalities, and optional reasoning config
4. Restart Zcode to pick up the changes

## Adding a New Model to an Existing Provider

Simply add a new entry under the provider's `"models"` object:

```json
"my-new-model": {
  "name": "My New Model",
  "limit": {
    "context": 128000,
    "output": 16384
  },
  "modalities": {
    "input": ["text"],
    "output": ["text"]
  }
}
```

## Notes

- The `bots-model-cache.v2.json` is auto-generated — Zcode rebuilds it from `config.json` + `credentials.json` on startup
- API keys are stored in `config.json` for custom providers, or in `credentials.json` (encrypted) for OAuth-based providers
- The `setting.json` controls which provider family is active (`providerFamilyDomain`) and which specific provider keys are selected (`modelProviderFamilySelectedKeys`)
