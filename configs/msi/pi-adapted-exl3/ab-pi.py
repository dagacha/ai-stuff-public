#!/usr/bin/env python3
"""Realistic coding prompts on the llama.cpp piadapt server. Same four prompts, seed and 20,480-token cap as
configs/msi/thinkingcap38-exl3/ab/ab.py (prompts imported from it, not copied). EXTRA is a JSON object merged
into the request body (thinking controls / sampling overrides).
Exit status 1 if a request fails or a reply does not end with finish_reason "stop" (the rows are
still written).
usage: ab-pi.py URL MODEL LABEL OUT.json EXTRA_JSON"""
import json, os, re, sys, time, urllib.request
from pathlib import Path

url, model, label, out = sys.argv[1:5]
extra = json.loads(sys.argv[5]) if len(sys.argv) > 5 else {}
SRC = str(Path(__file__).resolve().parent.parent.parent.parent / "configs/msi/thinkingcap38-exl3/ab/ab.py")
src = open(SRC, encoding="utf-8").read()
head = src.split("def metrics():")[0]
head = re.sub(r"^url, model, label, out = sys\.argv\[1:5\]$", "", head, flags=re.M)
ns = {}
exec(compile(head, SRC, "exec"), ns)
prompts = ns["prompts"]
assert len(prompts) == 4, list(prompts)


def call(body, timeout):
    headers = {"content-type": "application/json"}
    if os.environ.get("API_KEY"):   # servers that need a key
        headers["authorization"] = "Bearer " + os.environ["API_KEY"]
    req = urllib.request.Request(url + "/chat/completions", data=json.dumps(body).encode(), headers=headers)
    return json.loads(urllib.request.urlopen(req, timeout=timeout).read())


call({"model": model, "messages": [{"role": "user", "content": "Say hi."}], "max_tokens": 2000, **extra}, 300)  # warmup
res = []
bad = []
for name, content in prompts.items():
    body = {"model": model, "messages": [{"role": "user", "content": content}], "max_tokens": 20480,
            "temperature": 0.6, "top_p": 0.95, "top_k": 20, "min_p": 0.0, "seed": 42}
    body.update(extra)
    t0 = time.time()
    try:
        r = call(body, 1800)
    except Exception as e:
        print(name, "ERROR", e, flush=True)
        res.append({"label": label, "prompt": name, "error": str(e)})
        bad.append(f"{name}: request error")
        continue
    wall = time.time() - t0
    msg = r["choices"][0]["message"]; u = r["usage"]
    reasoning = msg.get("reasoning_content") or msg.get("reasoning") or ""
    row = {"label": label, "extra": extra, "prompt": name, "seed": 42,
           "prompt_tokens": u["prompt_tokens"], "completion_tokens": u["completion_tokens"],
           "reasoning_chars": len(reasoning), "answer_chars": len(msg.get("content") or ""),
           "finish": r["choices"][0]["finish_reason"], "wall_s": round(wall, 1),
           "tok_s": round(u["completion_tokens"] / wall, 1)}
    res.append(row); print(json.dumps(row), flush=True)
    if row["finish"] != "stop":
        bad.append(f"{name}: finish_reason {row['finish']}")
    with open(out + ".samples.jsonl", "a") as f:
        f.write(json.dumps({"label": label, "prompt": name, "reasoning": reasoning,
                            "answer": msg.get("content")}) + "\n")
json.dump(res, open(out, "w"), indent=1)
if bad:
    sys.exit("FAILED: " + "; ".join(bad))
