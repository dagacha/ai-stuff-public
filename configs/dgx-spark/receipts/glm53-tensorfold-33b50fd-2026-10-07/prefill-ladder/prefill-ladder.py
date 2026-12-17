#!/usr/bin/env python3
"""Prefill ladder: fresh random-prose prompts (never cached: a distinct seed each) at four sizes, 3 repeats,
reading the server's own prefill_s. Usage: prefill-ladder.py LABEL   (run next to the recipe's tools/client.py)"""
import json, sys, time, urllib.request
sys.dont_write_bytecode = True
sys.path.insert(0, "/home/dgx/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold/tools")
from client import URL, open_url, prose
label = sys.argv[1]
SIZES = [10_000, 40_000, 160_000, 248_000]      # ~8k, ~32k, ~128k, ~195k tokens
print(f"# {label} {time.strftime('%F %T %Z')} {URL}", flush=True)
for rep in range(3):
    for i, size in enumerate(SIZES):
        seed = 9000 + rep * 10 + i               # same prompts on every setup, none repeated within one boot
        body = {"model": "GLM-5.3-Flash-EXL3", "max_tokens": 8, "temperature": 0, "seed": 1,
                "chat_template_kwargs": {"enable_thinking": False},
                "messages": [{"role": "user", "content": prose(size, seed) + "\n\nReply with the single word: done"}]}
        t0 = time.time()
        r = json.load(open_url(urllib.request.Request(URL, json.dumps(body).encode(), {"Content-Type": "application/json"}), 3600))
        u = r["usage"]; p = r["tensorfold"].get("prefill_s"); c = (u.get("prompt_tokens_details") or {}).get("cached_tokens")
        print(f"{label} rep={rep} tok={u['prompt_tokens']} cached={c} prefill_s={p} tok_s={u['prompt_tokens']/p:.1f} wall_s={time.time()-t0:.1f}", flush=True)
print(f"# {label} done {time.strftime('%F %T %Z')}", flush=True)
