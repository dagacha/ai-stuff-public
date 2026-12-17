#!/usr/bin/env python3
"""Vision smoke for the Inkling pilot: one image, ask for the visible text. usage: vision.py URL MODEL [IMAGE]
Exit 1 if the request fails or the answer is empty. The answer is printed for a human to judge.
The environment variable API_KEY, if set, is sent as the bearer key. MAX_TOKENS sets the answer cap (default 600)."""
import base64, json, os, sys, time, urllib.request

url, model = sys.argv[1:3]
image = sys.argv[3] if len(sys.argv) > 3 else os.environ.get("IMAGE")
if not image:
    sys.exit("error: set the image (argv[3] or IMAGE)")
b64 = base64.b64encode(open(image, "rb").read()).decode()
body = {"model": model, "max_tokens": int(os.environ.get("MAX_TOKENS", 600)), "temperature": 0.2, "messages": [{"role": "user", "content": [
    {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + b64}},
    {"type": "text", "text": "Transcribe the main headline text in this image exactly, then describe the image in two sentences."}]}]}
t0 = time.time()
headers = {"content-type": "application/json"}
if os.environ.get("API_KEY"):
    headers["authorization"] = "Bearer " + os.environ["API_KEY"]
req = urllib.request.Request(url + "/chat/completions", data=json.dumps(body).encode(), headers=headers)
r = json.loads(urllib.request.urlopen(req, timeout=600).read())
ans = r["choices"][0]["message"].get("content") or ""
print("usage", r.get("usage"), "wall_s", round(time.time() - t0, 1), "finish", r["choices"][0].get("finish_reason"))
print("ANSWER:", ans)
sys.exit(0 if ans.strip() else 1)
