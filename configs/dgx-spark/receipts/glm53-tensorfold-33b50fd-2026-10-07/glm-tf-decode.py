#!/usr/bin/env python3
"""C1 decode receipt via the head proxy: temp 0, thinking off, max_tokens 400, streaming with usage.
Prints the exact prompts, TTFT, completion tokens, decode tok/s (tokens after first / time after first)."""
import json, sys, time, urllib.request
BASE = sys.argv[1] if len(sys.argv) > 1 else "http://10.10.0.1:8888"
PROMPTS = {
  "prose": "Explain how a hash map works: hashing, buckets, collisions and resizing. Plain prose, no code.",
  "code":  "Write a Python class LRUCache(capacity) with get(key) and put(key, value) in O(1) using OrderedDict. Code only.",
}
def run(label, prompt):
    body = {"model": "GLM-5.3-Flash-EXL3", "messages": [{"role": "user", "content": prompt}],
            "max_tokens": 400, "temperature": 0, "stream": True, "stream_options": {"include_usage": True},
            "chat_template_kwargs": {"enable_thinking": False}}
    req = urllib.request.Request(BASE + "/v1/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    t0 = time.perf_counter(); first = None; usage = None; n = 0
    with urllib.request.urlopen(req, timeout=300) as r:
        for line in r:
            line = line.decode().strip()
            if not line.startswith("data:") or line == "data: [DONE]": continue
            ev = json.loads(line[5:])
            if ev.get("usage"): usage = ev["usage"]
            ch = ev.get("choices") or []
            if ch and (ch[0].get("delta") or {}).get("content"):
                n += 1
                if first is None: first = time.perf_counter()
    t1 = time.perf_counter()
    ct = usage["completion_tokens"] if usage else n
    ttft = first - t0; dec = (ct - 1) / (t1 - first)
    print(f"{label:5s} prompt={prompt!r}")
    print(f"{label:5s} ttft={ttft:.3f}s completion_tokens={ct} content_deltas={n} total={t1-t0:.2f}s decode={dec:.1f} tok/s")
for k, v in PROMPTS.items():
    for i in range(3): run(f"{k}#{i+1}", v)
