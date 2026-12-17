#!/usr/bin/env python3
"""tools/needle.py for any OpenAI-compatible server: same prompt (prose(248000, 777), secret at 60 % depth), reports the
server prefill_s when present (TensorFold) and always the client wall time. Usage: needle-kindling.py [label] [size]"""
import json, os, sys, time, urllib.request
sys.dont_write_bytecode = True
sys.path.insert(0, "/home/dgx/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold/tools")
from client import URL, open_url, prose
SECRET = "violet-harbor-7291"
label = sys.argv[1] if len(sys.argv) > 1 else "needle"
size = int(sys.argv[2]) if len(sys.argv) > 2 else 248_000
hay = prose(size, 777).split(". "); hay.insert(int(len(hay) * 0.6), f"Remember this: the secret passphrase is {SECRET}")
prompt = ". ".join(hay) + "\n\nWhat is the secret passphrase mentioned in the text above? Reply with the passphrase only."
body = {"model": os.environ.get("MODEL", "GLM-5.3-Flash-EXL3"), "max_tokens": 2048, "temperature": 0, "seed": 1234,
        "messages": [{"role": "user", "content": prompt}]}
if os.environ.get("NO_THINK"): body["chat_template_kwargs"] = {"enable_thinking": False}
t0 = time.time()
reply = json.load(open_url(urllib.request.Request(URL, json.dumps(body).encode(), {"Content-Type": "application/json"}), 3600))
content = reply["choices"][0]["message"].get("content") or ""; ok = SECRET in content
u = reply["usage"]; srv = reply.get("tensorfold", {}).get("prefill_s")
print(f"{label}: needle {u['prompt_tokens']} tok, completion {u.get('completion_tokens')} tok, server prefill_s {srv}, "
      f"wall {time.time() - t0:.1f} s, answer {content.strip()[-80:]!r}: {'CORRECT' if ok else 'WRONG'}", flush=True)
sys.exit(0 if ok else 1)
