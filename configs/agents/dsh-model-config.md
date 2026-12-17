# DeepSeek Harness (dsh) — model configuration

**Status:** active — verified 2026-09-16; migration section verified 2026-10-07; porting and validation notes verified 2026-12-16

How to enter model/provider configs in the **DeepSeek Harness** (`dsh`),
DeepSeek's agent harness, launched with `npx @deepseek-ai/dsh web` (browser UI)
or `dsh` / `dsh --profile headless "task"` (CLI). This documents the
*agent-side* config: where providers and models live, the exact YAML shape,
and how to port a provider from Pi's `models.json`.

> The server side of the LAN endpoints referenced below (DGX Spark, MSI,
> Bosgame) is covered in [`../dgx-spark/`](../dgx-spark/),
> [`../msi/`](../msi/) and [`../bosgame/`](../bosgame/).

## Where dsh stores model config

`DSH_HOME` defaults to `~/.dsh`:

| File | Purpose |
|------|---------|
| `~/.dsh/settings.yaml` | **Primary config on pre-2026-10 releases** — custom providers, models, default model. This is the file you edit. |
| `~/.dsh/profiles/<profile>/cordis.patch.yml` | **Primary config on 2026-10+ releases** (desktop/web/headless profiles) — the `llm-pi-ai` and `agent-default-model` sections live in this patch layer. See [The settings migration](#the-settings-migration-settingsyaml--profile-patch-layer) below. |
| `~/.dsh/.credentials.yaml` | **API keys** — `refs:` map of env-var name → key value, plus the browser-session grant. Never hand-edit while a session is live; the app rewrites it. |
| `~/.dsh/storages/` | Session/workspace storage — auto-managed. |

The web UI exposes the same state: **Settings → Models** lists providers with
*Edit* / *Delete* buttons, **Add provider** (built-in catalog) and **Add a
custom provider** (hand-entered), plus an **Open configuration file** button
that opens `settings.yaml` directly. On migrated installs the button still
targets `settings.yaml` — when the migration rename has already taken the
file, the button creates a new, empty one, and what you save there goes
through the one-time import on the next boot, not live. Edit the
[profile patch layer](#the-settings-migration-settingsyaml--profile-patch-layer)
instead. UI edits and file edits are the same
state — pick one and stick to it.

## The settings migration (`settings.yaml` → profile patch layer)

Releases from 2026-10 no longer read `settings.yaml` as the live config.
On first boot they import it once: each top-level section is written into
the patch layer of the profile that boots first
(`~/.dsh/profiles/<profile>/cordis.patch.yml`) as an entry of the same id —
the `llm-pi-ai` providers land as

```yaml
- id: llm-pi-ai
  name: "@deepseek-ai/dsh-llm-pi-ai"
  config:
    providers:
      <provider-id>:
        # ...same provider shape as the settings.yaml example below
```

`agent-default-model` becomes its own `- id: agent-default-model` entry.
After the import the original file is renamed to
`~/.dsh/settings.yaml.imported` — that rename is the marker that the
migration ran. A section the running composition rejects is logged and
stays only in the renamed file.

Practical consequences:

- **Check which state you are in before editing.** On a release before
  2026-10 (no `settings.yaml.imported` after first boot) edit
  `settings.yaml` directly. On 2026-10+ that state does not persist past
  first boot — once the rename is present, edit
  `~/.dsh/profiles/<profile>/cordis.patch.yml` (desktop, web and headless
  each have their own; copy your edit into every profile you use).
- **The YAML shape of a provider is unchanged** — only its location and
  nesting (an entry list with `id:`/`name:`/`config:` around it) differ.
- **Profile reload policy:** the desktop profile reloads patches at
  startup, the web profile live. Restart the desktop app after editing its
  patch file.
- **The clobber gotcha still applies** to a running desktop app: back the
  patch file up, edit, restart.

## `settings.yaml` format

```yaml
llm-pi-ai:
  providers:
    <provider-id>:
      displayName: Display Name        # label in the UI picker
      api: openai-completions          # OpenAI chat-completions wire format
      baseURL: http://host:port/v1
      # auth — exactly one of:
      apiKeyEnv: SOME_ENV_VAR          # resolved from .credentials.yaml refs
      # - or -
      headers:
        Authorization: Bearer <key>    # inline key (fine for inert LAN keys)
      compat:                          # optional — endpoint capability flags
        supportsDeveloperRole: false
        supportsReasoningEffort: false
        supportsUsageInStreaming: true
        maxTokensField: max_tokens
        thinkingFormat: qwen-chat-template
      reasoning: low                   # optional — provider-level default effort
      models:
        - id: model-id                 # verbatim id the endpoint serves
          name: Display Name           # optional, cosmetic
          input: [ text, image ]       # optional modalities
          contextWindow: 262144        # tokens
          maxTokens: 32768             # max output tokens
          reasoningEfforts:            # optional — closed list; picker offers
            off: off                   #   only these keys (`off: null`/empty =
            low: low                   #   offered-but-sends-nothing, not hidden)
            medium: medium
            high: high
agent-default-model:                   # optional — harness default selection
  provider: deepseek-official
  model: deepseek-v4-flash
  reasoningEffort: high
```

### Field notes

- **`reasoningEfforts`** maps the UI's effort levels (`off`, `minimal`, `low`,
  `medium`, `high`, `xhigh`, `max`) onto the values actually sent to the
  backend. Declaring it is a closed list: the picker offers **only the keys
  the dict names** — any level without a key is hidden. (The raw pi-ai rule —
  absent `off`/`minimal`/`low`/`medium`/`high` are still offered, only
  `xhigh`/`max` need an explicit key — does not apply; dsh overrides it.)
  `off` is the one level allowed a `null`/empty value, and that means
  *offered, send nothing* — not hidden; any other `null` key is rejected at
  load. So a model that thinks unless told not to needs `off: off` (declared
  and sending the wire spelling `off`), and folding multiple UI levels onto
  one backend value works when the backend only understands a few (e.g.
  `minimal: low, low: low, medium: low, high: high, xhigh: max, max: max`).
- **`thinkingFormat`** tells dsh how to inject thinking into the request.
  Values used in this doc: `qwen` (vLLM Qwen serving, top-level
  `enable_thinking`), `qwen-chat-template` (`chat_template_kwargs.enable_thinking`
  + `preserve_thinking`), `chat-template` (raw `chat_template_kwargs`), and
  `deepseek` (sends `thinking: {type: enabled}` for any non-off effort and
  `thinking: {type: disabled}` when off is selected, plus `reasoning_effort`
  when `supportsReasoningEffort` is set). Match it to what the serving stack
  expects — wrong values produce silently-degraded or rejected reasoning.
- **`maxTokensField: max_tokens`** — needed for vLLM endpoints that reject
  the OpenAI `max_completion_tokens` field.
- **`compat.supportsReasoningEffort: false`** — set when the endpoint ignores
  `reasoning_effort`; dsh then relies on `thinkingFormat`/chat-template
  injection instead.

### Auth: `apiKeyEnv` vs inline `headers`

- `apiKeyEnv: NAME` → dsh looks up `NAME` in `~/.dsh/.credentials.yaml`
  under `refs:`. Use this for real keys (DeepSeek, DashScope) so the key
  stays out of `settings.yaml`.
- `headers: { Authorization: Bearer <key> }` → inline. Fine for inert LAN
  keys (`local`, `unused`) where there is nothing sensitive to protect.

`~/.dsh/.credentials.yaml` shape (values redacted):

```yaml
version: 1
records:
  client-connection/browser-session:
    kind: grant
    payload:
      secret: "****"
      version: 1
refs:
  DEEPSEEK_API_KEY: "sk-****"
  DGX_SPARK_API_KEY: local
```

## Built-in DeepSeek provider

The **DeepSeek** provider (id `deepseek-official`) ships with dsh and needs
no `settings.yaml` entry — only a key:

1. Web UI: **Settings → Models → DeepSeek → Edit**, paste the API key; or
2. put `DEEPSEEK_API_KEY` under `refs:` in `~/.dsh/.credentials.yaml`.

Missing key symptom: turns fail with
`no API key for provider route "deepseek-official"`.

## Worked example: `msioffice` provider (active lane, 2026-12-16)

A LAN box (RTX 5090) serving **Inkling 2 Mini pi-adapted** on Basalt 0.8.0. Inkling is in production
since 2026-11-23 ([lane report](../../benchmarks/lane-assessments/report-msi-inkling-2-mini-basalt.md)).
The only model id is `inkling-2-mini-basalt`. Basalt 0.8.0 answers an unknown id with Inkling and
gives no error, so check the id with `GET /v1/models`. This entry has the values of the Pi
configuration of the benchmarks. It was not run in dsh. It sets no effort, so the server uses its
default, `high`:

```yaml
llm-pi-ai:
  providers:
    msioffice:
      displayName: msioffice
      api: openai-completions
      baseURL: http://100.<tailscale-ip-1>:8100/v1
      headers:
        Authorization: Bearer unused
      compat:
        supportsDeveloperRole: false
        supportsUsageInStreaming: true
        maxTokensField: max_tokens
      models:
        - id: inkling-2-mini-basalt
          name: Inkling 2 Mini pi-adapted (Basalt, 262K)
          input: [ text ]
          contextWindow: 262144
          maxTokens: 32768
```

### Rollback lane: ThinkingCap (do not register while Inkling runs)

The same box serving **ThinkingCap-Qwen3.8-27B EXL3 5.5bpw** on
exllamav3 with MTP drafting and vision, production 2026-09-24 to 2026-11-23 per
[`../msi/serve-qwen38-exl3.sh`](../msi/serve-qwen38-exl3.sh). The canonical
model id is `thinkingcap-qwen3.8-27b-exl3-5.5bpw`. The server also answers to
the legacy ids `qwen3.8-27b-exl3-5.5bpw`, `qwen3.8-27b-nvfp4`, `qwen3.8-27b`
and `qwen3.6-27b-nvfp4`, so a harness that still sends one of them keeps
working, but register only the canonical id. Clients must send
`frequency_penalty: 0` (the engine degenerates long generations with a
cumulative frequency penalty). `settings.yaml` entry while that lane runs:

```yaml
llm-pi-ai:
  providers:
    msioffice:
      displayName: msioffice
      api: openai-completions
      baseURL: http://100.<tailscale-ip-1>:8100/v1
      headers:
        Authorization: Bearer unused
      compat:
        supportsDeveloperRole: false
        supportsReasoningEffort: true
        supportsUsageInStreaming: true
        maxTokensField: max_tokens
        thinkingFormat: qwen
      reasoning: low
      models:
        - id: thinkingcap-qwen3.8-27b-exl3-5.5bpw
          name: ThinkingCap-Qwen3.8-27B (EXL3 5.5bpw, 256K, vision, reasoning)
          input: [ text, image ]
          contextWindow: 262144
          maxTokens: 32768
          reasoningEfforts:
            low: low
            medium: medium
            xhigh: xhigh
```

Earlier `msioffice` lanes, kept for the record and not to be registered:
Qwen3.8-27B NVFP4 on vLLM (`qwen3.8-27b-nvfp4`, text only; now the rollback
lane `qwen38.service`), Qwen3.8-27B EXL3 base (2026-09-03 .. 09-24),
ThinkingCap-Qwen3.6-27B-NVFP4 on vLLM (2026-07-22 .. 09-03) and Qwen3.6-27B
AEON XS. Gemma-4-31B QAT (llama.cpp) on the same port is dormant: its unit is
disabled because the GPU fits one engine.

## Worked example: `xiaomi-token-plan-ams` provider (live config)

A Xiaomi token-plan endpoint (MiMo models) reached over the public internet.
Unlike the LAN examples above it uses a **real API key** (so `apiKeyEnv` →
`.credentials.yaml` `refs:`, not inline `headers`), a **`deepseek`** thinking
format, and a **1M-token** context window. All four served models are
registered; each carries a `reasoningEfforts` block with an explicit
`off: off` so the picker can switch thinking off (the `deepseek` format sends
`thinking: {type: disabled}` for it). The Pi source had `reasoning: true` but
no `thinkingLevelMap` to port, so the effort levels are a sensible default.
Shown exactly as it exists in `settings.yaml`:

```yaml
llm-pi-ai:
  providers:
    xiaomi-token-plan-ams:
      displayName: Xiaomi AMS (MiMo)
      api: openai-completions
      baseURL: https://token-plan-ams.xiaomimimo.com/v1
      apiKeyEnv: XIAOMI_AMS_API_KEY          # real key → refs in .credentials.yaml
      compat:                                # flags permitted by the openai-completions gate
        supportsStrictMode: true
        requiresReasoningContentOnAssistantMessages: true
        thinkingFormat: deepseek
      models:
        - id: mimo-v2.5
          name: MiMo-V2.5 (1M, vision, reasoning)
          input: [ text, image ]
          contextWindow: 1048576
          maxTokens: 131072
          reasoningEfforts:
            off: off
            low: low
            medium: medium
            high: high
            max: max
        - id: mimo-v2.5-pro
          name: MiMo-V2.5-Pro (1M, reasoning)
          input: [ text ]
          contextWindow: 1048576
          maxTokens: 131072
          reasoningEfforts:
            off: off
            low: low
            medium: medium
            high: high
            max: max
        - id: mimo-v2.6-flash
          name: MiMo-V2.6-Flash (1M, vision, reasoning)
          input: [ text, image ]
          contextWindow: 1048576
          maxTokens: 131072
          reasoningEfforts:
            off: off
            low: low
            medium: medium
            high: high
            max: max
        - id: mimo-v2.6-pro
          name: MiMo-V2.6-Pro (1M, vision, reasoning)
          input: [ text, image ]
          contextWindow: 1048576
          maxTokens: 131072
          reasoningEfforts:
            off: off
            low: low
            medium: medium
            high: high
            max: max
```

The matching key ref in `~/.dsh/.credentials.yaml` (value redacted):

```yaml
refs:
  XIAOMI_AMS_API_KEY: "tp-****"
```

> **Note:** `supportsStrictMode` and
> `requiresReasoningContentOnAssistantMessages` are allowed here because the
> `openai-completions` compat gate offers them (see the field-mapping table
> below). Do not copy other Pi `compat` flags verbatim without checking the
> target protocol's gate.

## Porting a provider from Pi (`models.json` → dsh config)

Pi defines custom providers in `~/.pi/agent/models.json` under `providers`.
Field mapping (the dsh column shows the `settings.yaml` spelling; on
migrated installs the same fields sit under the `config:` of the
`llm-pi-ai` entry in `cordis.patch.yml` — see
[the settings migration](#the-settings-migration-settingsyaml--profile-patch-layer)):

| Pi `models.json` | dsh `settings.yaml` | Notes |
|---|---|---|
| provider key (`msioffice`) | provider key | keep the same id; dsh also accepts `-` where Pi uses `_` |
| `baseUrl` | `baseURL` | verbatim |
| `api: "openai-completions"` | `api: openai-completions` | same value |
| `apiKey` | `apiKeyEnv` (via `.credentials.yaml` refs) **or** inline `headers.Authorization` | inert LAN keys → inline; real keys → `apiKeyEnv` |
| `compat.*` | `compat.*` | same field names, but only flags offered by the target wire protocol's gate. For example, `supportsMidConvoSystemMessages` is not offered for `openai-completions` (though `anthropic-messages` offers it); carrying it over on an `openai-completions` route rejects that entry at load, with a diagnostic naming the unsupported field. |
| — | `displayName` | picker label (Pi has none; use the provider id) |
| model `id` | model `id` | verbatim — must match the endpoint's served id |
| model `name` | model `name` | cosmetic |
| model `contextWindow` | `contextWindow` | verbatim |
| model `maxTokens` | `maxTokens` | verbatim — do **not** downgrade (an 8192 cap silently truncates long agent turns) |
| model `input` | `input` | verbatim (`[text]`, `[text, image]`) |
| model `reasoning: true` + `thinkingLevelMap` | `reasoningEfforts` | re-key Pi's `minimal/low/medium/high/xhigh/max` map to dsh's `off/minimal/low/medium/high/xhigh/max`; closed list — only keys present are offered; `off` may be `null`/empty (offered, sends nothing) |
| model `cost` | — | no dsh equivalent; local models are free |
| — | `reasoning` (provider level) | optional default effort, e.g. `low` |

## Syncing config between machines

The model config is machine-independent — copy it whole, in whichever state
the source machine is in:

- Old format: `~/.dsh/settings.yaml` → the target imports it on next boot,
  into whichever profile boots first (desktop, web or headless). The other
  profiles stay without the provider set — copy the imported entries into
  their patch layers too.
- Migrated format: `~/.dsh/profiles/<profile>/cordis.patch.yml` per profile
  (or keep using `settings.yaml` on the target and let it import).

```bash
scp <user>@<laptop>:.dsh/settings.yaml ~/.dsh/settings.yaml
```

On a migrated source machine `~/.dsh/settings.yaml` no longer exists (only
the `.imported` rename) — copy `~/.dsh/profiles/<profile>/cordis.patch.yml`
per profile instead.

Do **not** copy `.credentials.yaml` between machines: it is machine-scoped
(browser-session grant + local key refs). Re-enter the DeepSeek key on the
target machine via Settings → Models → DeepSeek → Edit.

After any change: the web profile picks the new config up live; the desktop
profile reads the config at boot, so restart the app. A headless run is a
fresh process every time — there is nothing to restart.

## Gotchas

- **Docker hostnames don't resolve off-network.** `baseURL`s like
  `http://spark-head:8888/v1` or `http://spark-indie:8888/v1` only resolve
  inside the DGX Spark cluster's Docker network. From a Mac, use the
  Tailscale IP/hostname instead (or run the harness on the cluster).
- **`model id` must match the endpoint exactly.** Verify with
  `curl -s <baseURL>/models` before adding — many servers reject a wrong id
  at request time, not config time. Basalt 0.8.0 (MSI) does not reject it: it answers with the
  model that it serves.
- **`maxTokens` is a hard output cap.** Carry over Pi's value verbatim when
  porting; the picker does not warn about truncation.
- **`reasoningEfforts` with all-`off`/null levels** renders a model with no
  usable reasoning levels — keep at least one non-null thinking level for
  reasoning models (a declared dict must also offer something beyond `off`,
  or dsh rejects that model entry at load).
- **`dsh --dump-config` does not validate routes.** Route validation runs at
  registration, after composition, so `dsh --dump-config` prints a bad entry
  without error. In `dsh` 0.3.0-rc.3, startup reads stored profiles in deferred
  mode: an invalid model entry is omitted with a route diagnostic while valid
  models and providers still load (strict settings writes reject the whole
  write). An unchanged picker after a restart can also result from editing a
  different profile, a missing named key, or a build/failure path that keeps
  the last good model list. Check the active desktop profile, route
  diagnostics, and new entries against the effort and compat rules above rather
  than treating an unchanged picker as proof of an all-or-nothing rejection.
- **The web UI and the file are the same state.** A UI save can clobber a
  file edit made while the app runs. This bites the desktop app, which also
  reloads its patch layer only at startup — back the file up, edit,
  restart. The web profile picks file edits up live, but a UI save can
  still race an in-flight file edit — stop the app (or edit through the
  UI) when both are in play.
- **Don't commit real keys.** This repo's convention: inert LAN keys
  (`local`, `unused`) are fine in docs; real keys live only in
  `.credentials.yaml` / `.env` (gitignored).
