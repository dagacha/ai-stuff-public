# Pi — model configuration

**Status:** active — verified 2026-10-15

How the Pi coding agent (`pi`, npm `@earendil-works/pi-coding-agent`) stores
model and provider config. This documents the files, the credential model,
and how to sync config to a new machine. The gateway provider (`cliproxy`)
is covered in [`../unified-model-gateway.md`](../unified-model-gateway.md)
§5. For porting a provider into dsh, see the Pi→dsh field mapping in
[`dsh-model-config.md`](./dsh-model-config.md#porting-a-provider-from-pi-modelsjson--dsh-config).

## Where pi stores config

`pi` reads everything from `~/.pi/agent/`:

| File | Purpose |
|------|---------|
| `models.json` | **Primary config** — custom providers and models. This is the file you edit. |
| `auth.json` | **Credentials** — one entry per provider id (`{"type": "api_key", "key": ...}`, or `oauth` for login flows). |
| `settings.json` | Default provider/model, default thinking level, theme. |
| `extensions/*.ts` | TypeScript extensions. Config-bearing ones define providers (e.g. `gateway.ts` defines `cliproxy`). A disabled extension is renamed with a `.disabled` suffix (e.g. `gateway.ts.disabled`). |
| `models-store.json` | Auto-managed cache of discovered models per provider. Do not edit or sync. |
| `sessions/`, `trust.json`, `bin/` | Session storage, directory trust, bundled tools. Auto-managed. |

## Provider format (`models.json`)

```json
{
  "providers": {
    "<provider-id>": {
      "baseUrl": "http://100.<tailscale-ip-1>:8100/v1",
      "api": "openai-completions",
      "apiKey": "unused",
      "compat": {
        "supportsDeveloperRole": false,
        "supportsReasoningEffort": true,
        "thinkingFormat": "qwen",
        "supportsUsageInStreaming": true,
        "maxTokensField": "max_tokens"
      },
      "models": [
        {
          "id": "thinkingcap-qwen3.8-27b-exl3-5.5bpw",
          "name": "ThinkingCap Qwen3.8-27B (EXL3 5.5bpw, vision, 262K, reasoning)",
          "reasoning": true,
          "input": ["text", "image"],
          "contextWindow": 262144,
          "maxTokens": 32768,
          "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 },
          "thinkingLevelMap": { "minimal": null, "low": "low", "medium": "medium", "high": null, "xhigh": "xhigh", "max": null }
        }
      ]
    }
  }
}
```

- `id` is sent verbatim as the request's `model` field — it must match the
  endpoint exactly. Verify with `curl -s <baseUrl>/models` before adding.
  The example above is for the ThinkingCap rollback lane. Since 2026-11-23 the MSI lane serves `inkling-2-mini-basalt`.
  Basalt 0.8.0 answers an unknown `id` with Inkling and gives no error.
- `compat` carries per-endpoint quirks (thinking format, token field,
  streaming usage). Copy it from a working provider on the same server
  software; a wrong `thinkingFormat` silently mangles reasoning.
- Cloud providers may use model-level `options` (e.g. `temperature`,
  `thinking`) instead of a `thinkingLevelMap`.

## Credentials (`auth.json`)

- One entry per provider id. `api_key` entries are plain keys and copy fine
  between machines. `oauth` entries hold login tokens — if a copy fails,
  re-run the login flow on the target.
- The `apiKey` string in `models.json` is the fallback pi uses when
  `auth.json` has no entry for that provider id. The live credential is the
  `auth.json` entry: the fleet's bailian provider carries a literal
  `"$DASHSCOPE_API_KEY"` placeholder in `models.json`, and no machine sets
  that env var — requests work because `auth.json` holds the real key.
- Do not commit real keys. Repo convention: inert LAN keys (`local`,
  `unused`) are fine in docs; real keys live only in `auth.json` on each
  machine.

## The gateway override

If `extensions/gateway.ts` is enabled, its `models[]` is the sole source of
truth for the `cliproxy` provider — any `cliproxy` block in `models.json`
is fully overridden (gateway doc §5, Pitfall 8). Add gateway models by
editing the extension, not `models.json`. Verify with
`pi -p --model cliproxy/<id> -na "say hi"`.

## Syncing config between machines

The model config is machine-independent — copy it whole, then fix up
credentials and reachability. Example, syncing to `ubuntu@<host>`:

```bash
# 1. Back up the target files (convention: fleet-sync timestamp)
ssh ubuntu@<host> 'ts=$(date +%Y%m%d-%H%M%S); cp ~/.pi/agent/models.json ~/.pi/agent/models.json.bak.fleet-sync-$ts; cp ~/.pi/agent/auth.json ~/.pi/agent/auth.json.bak.fleet-sync-$ts'

# 2. Copy
scp ~/.pi/agent/models.json ubuntu@<host>:.pi/agent/models.json

# 3. Verify byte-identical
shasum -a 256 ~/.pi/agent/models.json
ssh ubuntu@<host> 'sha256sum ~/.pi/agent/models.json'

# 4. Merge credentials — do not overwrite auth.json; the target may carry
#    its own providers. Copy one entry:
python3 -c "import json;print(json.dumps({'<provider-id>': json.load(open('$HOME/.pi/agent/auth.json'))['<provider-id>']))" \
  | ssh ubuntu@<host> 'python3 -c "import json,sys;p=\"$HOME/.pi/agent/auth.json\";d=json.load(open(p));d.update(json.load(sys.stdin));json.dump(d,open(p,\"w\"),indent=2)"'
```

Then verify:

- **Every `baseUrl` must be reachable from the target machine.** LAN
  addresses are Tailscale IPs/names; probe them:
  `timeout 3 bash -c "echo > /dev/tcp/<host>/<port>"`. An old copy on the
  target may point at a stale port — compare against the source config,
  not just against reachability.
- **Confirm a model actually answers**, not just that it is listed:
  `pi -p --model <provider>/<id> -na "say hi"`, or a real request with the
  `auth.json` key:

  ```bash
  curl -s <baseUrl>/chat/completions \
    -H "Authorization: Bearer <key>" -H "Content-Type: application/json" \
    -d '{"model":"<id>","messages":[{"role":"user","content":"say hi"}],"max_tokens":20}'
  ```

## Gotchas

- **Do not bulk-copy `extensions/`.** Extensions can define providers bound
  to one machine (e.g. `msioffice-gemma.ts`). Copy named extensions on
  purpose; behavior extensions like `permission-gate.ts` may already exist
  on the target.
- **Merge, never overwrite, `auth.json`.** The target typically carries its
  own provider entries; overwriting the file loses them.
- **Servers move ports.** A config that was correct last month may point at
  a dead endpoint (observed: bosgame moved 8080 → 8081). Reachability of
  the listed port is part of the check, not just host reachability.
- **`pi` must be installed for the config to matter.** The config is inert
  until `npm install -g @earendil-works/pi-coding-agent` runs on the
  target.
