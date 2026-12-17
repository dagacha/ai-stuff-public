#!/usr/bin/env python3
"""prefill-ladder.py for servers without a prefill_s field: same prompts (seeds 9000+rep*10+i, sizes ~8k/32k/128k/195k tok),
3 repeats, streaming, TTFT = first delta with text (client wall), tok_s = prompt_tokens / TTFT. Usage: prefill-ladder-ttft.py LABEL"""
import json, sys, time, urllib.request
sys.dont_write_bytecode = True
sys.path.insert(0, "/home/dgx/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold/tools")
from client import URL, open_url, prose
label = sys.argv[1]
SIZES = [10_000, 40_000, 160_000, 248_000]
print(f"# {label} {time.strftime('%F %T %Z')} {URL} (client TTFT, thinking off)", flush=True)
for rep in range(3):
    for i, size in enumerate(SIZES):
        seed = 9000 + rep * 10 + i
        body = {"model": "GLM-5.3-Flash-EXL3", "max_tokens": 8, "temperature": 0, "seed": 1, "stream": True,
                "stream_options": {"include_usage": True}, "chat_template_kwargs": {"enable_thinking": False},
                "messages": [{"role": "user", "content": prose(size, seed) + "\n\nReply with the single word: done"}]}
        t0 = time.time(); first = None; usage = None
        with open_url(urllib.request.Request(URL, json.dumps(body).encode(), {"Content-Type": "application/json"}), 3600) as r:
            for line in r:
                line = line.decode().strip()
                if not line.startswith("data:") or line == "data: [DONE]": continue
                ev = json.loads(line[5:])
                if ev.get("usage"): usage = ev["usage"]
                ch = ev.get("choices") or []
                d = (ch[0].get("delta") or {}) if ch else {}
                if first is None and (d.get("content") or d.get("reasoning_content") or d.get("reasoning")):
                    first = time.time()
        ttft = (first or time.time()) - t0; pt = usage["prompt_tokens"]; c = (usage.get("prompt_tokens_details") or {}).get("cached_tokens")
        print(f"{label} rep={rep} tok={pt} cached={c} ttft_s={ttft:.2f} tok_s={pt/ttft:.1f} wall_s={time.time()-t0:.1f}", flush=True)
print(f"# {label} done {time.strftime('%F %T %Z')}", flush=True)
