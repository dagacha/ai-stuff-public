#!/usr/bin/env python3
"""Smoke test for the Inkling/Basalt prod lane.
usage: smoke.py [URL] [MODEL] [BRIDGE_URL] [IMAGE]
Eight checks on URL (default: port 8101, not streamed): /v1/models, two decode runs, prefill (a fresh ~27K-token
prompt), a tool call, tool_choice none, the reasoning field, and vision.
One more check on BRIDGE_URL (optional; "-" or unset skips it): the tool call again, streamed (SSE),
with the call put together from the pieces. It is printed as its own line, "bridge-stream-tool-call".
IMAGE (argv[4] or env IMAGE; required) is the fixture image for the vision check.
Prints one line per check; exit 1 on any FAIL. Tests of the check functions: test-smoke.py (no server)."""
import base64, json, random, sys, time, urllib.request

URL = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8101/v1"
MODEL = sys.argv[2] if len(sys.argv) > 2 else "inkling-2-mini-basalt"
BRIDGE = sys.argv[3] if len(sys.argv) > 3 else None
IMAGE = sys.argv[4] if len(sys.argv) > 4 else None
import os
# Bridge check: optional. BRIDGE="-" (or unset) skips the bridge-stream check.
BRIDGE = BRIDGE if BRIDGE not in (None, "") else os.environ.get("BRIDGE", "-")
IMAGE = IMAGE or os.environ.get("IMAGE", "")
if not IMAGE or not os.path.exists(IMAGE):
    sys.exit("set IMAGE (argv[4] or env) to an image file; see header")
# The headline of IMAGE starts "ThinkingCap + FP8 quantization + MTP decoding runs 5-7x faster ...".
VISION_WORDS = ("thinkingcap", "fp8", "mtp")
fails = []

TOOLS = [{"type": "function", "function": {"name": "get_weather", "description": "Current weather for a city.",
          "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}]
WEATHER = [{"role": "user", "content": "What is the weather in Lisbon right now?"}]


def tool_call_problem(tool_calls):
    """None if tool_calls is one complete get_weather call for Lisbon with an ID, else what is wrong."""
    if len(tool_calls or []) != 1:
        return "%d tool calls, not 1" % len(tool_calls or [])
    tc = tool_calls[0]
    if not isinstance(tc.get("id"), str) or not tc["id"]:
        return "no call ID"
    fn = tc.get("function") or {}
    if fn.get("name") != "get_weather":
        return "function %r" % fn.get("name")
    try:
        args = json.loads(fn.get("arguments") or "")
    except ValueError:
        return "arguments do not parse: %r" % fn.get("arguments")
    city = args.get("city") if isinstance(args, dict) else None
    if not isinstance(city, str) or "lisbon" not in city.lower():
        return "city is %r, not Lisbon" % (city,)
    return None


def no_tools_problem(msg):
    """None if the answer to tool_choice none is text and has no structured call, else what is wrong."""
    if msg.get("tool_calls"):
        return "%d structured tool calls" % len(msg["tool_calls"])
    if not (msg.get("content") or "").strip():
        return "no text in the answer"
    return None


def vision_problem(answer):
    """None if the answer has the words of the fixture headline, else what is wrong."""
    missing = [w for w in VISION_WORDS if w not in (answer or "").lower()]
    return ("the headline words %s are not in the answer" % missing) if missing else None


def stream_tool_calls(lines):
    """(tool calls put together from SSE lines, True if the stream ended with [DONE])."""
    calls, done = {}, False
    for line in lines:
        if isinstance(line, bytes):
            line = line.decode("utf-8", "replace")
        line = line.strip()
        if not line.startswith("data:"):
            continue
        data = line[5:].strip()
        if data == "[DONE]":
            done = True
            break
        for choice in json.loads(data).get("choices") or []:
            for piece in (choice.get("delta") or {}).get("tool_calls") or []:
                c = calls.setdefault(piece.get("index", 0), {"id": None, "type": "function", "function": {"name": None, "arguments": ""}})
                c["id"] = piece.get("id") or c["id"]
                fn = piece.get("function") or {}
                c["function"]["name"] = fn.get("name") or c["function"]["name"]
                c["function"]["arguments"] += fn.get("arguments") or ""
    return [calls[i] for i in sorted(calls)], done


def request(url, body, timeout=600):
    return urllib.request.urlopen(urllib.request.Request(url + "/chat/completions", data=json.dumps(dict(body, model=MODEL)).encode(),
                                                         headers={"content-type": "application/json"}), timeout=timeout)


def post(body, timeout=600):
    t0 = time.time()
    r = json.loads(request(URL, body, timeout).read())
    return r, time.time() - t0


def check(name, ok, detail):
    print(("PASS " if ok else "FAIL ") + name + ": " + detail, flush=True)
    if not ok:
        fails.append(name)


def main():
    # 1 models
    try:
        m = json.loads(urllib.request.urlopen(URL + "/models", timeout=10).read())
        ids = [x["id"] for x in m.get("data", [])]
        check("models", MODEL in ids, str(ids))
    except Exception as e:
        check("models", False, repr(e))

    # 2 decode speed (two runs; wall-clock including thinking)
    for label, prompt in (("decode-prose", "Write a 900-word essay on the history of the lighthouse."),
                          ("decode-code", "Write a complete Python module implementing an LRU cache, a trie and a binary heap, with docstrings.")):
        try:
            r, dt = post({"messages": [{"role": "user", "content": prompt}], "max_tokens": 2500, "temperature": 0.7})
            u = r["usage"]
            check(label, u["completion_tokens"] > 300, "%d tok in %.1fs = %.0f tok/s (finish %s)" % (
                u["completion_tokens"], dt, u["completion_tokens"] / dt, r["choices"][0]["finish_reason"]))
        except Exception as e:
            check(label, False, repr(e))

    # 3 prefill: fresh prompt so no cached prefix helps
    try:
        random.seed(time.time())
        words = ["alpha", "bravo", "delta", "river", "stone", "amber", "cloud", "ember", "frost", "grove", "seven", "north"]
        filler = " ".join(random.choice(words) + str(random.randint(0, 999)) for _ in range(12000))
        r, dt = post({"messages": [{"role": "user", "content": "Token soup follows.\n" + filler +
                      "\nReply with the single word OK."}], "max_tokens": 400, "reasoning_effort": "none"})
        u = r["usage"]
        check("prefill", u["prompt_tokens"] > 20000, "%d prompt tok + %d completion in %.2fs (~%.0f tok/s overall)" % (
            u["prompt_tokens"], u["completion_tokens"], dt, u["prompt_tokens"] / dt))
    except Exception as e:
        check("prefill", False, repr(e))

    # 4 tool call: one complete call with an ID and the city of the request
    try:
        r, dt = post({"messages": WEATHER, "tools": TOOLS, "max_tokens": 1500})
        msg = r["choices"][0]["message"]
        problem = tool_call_problem(msg.get("tool_calls"))
        check("tool-call", problem is None, (problem + "; " if problem else "") + json.dumps(msg.get("tool_calls"))[:200] +
              ("" if msg.get("tool_calls") else " content=" + repr((msg.get("content") or "")[:160])))
    except Exception as e:
        check("tool-call", False, repr(e))

    # 5 tool_choice none on the request that gives a call in check 4: text comes back, and no structured call
    try:
        r, dt = post({"messages": WEATHER, "tools": TOOLS, "tool_choice": "none", "max_tokens": 1500})
        msg = r["choices"][0]["message"]
        problem = no_tools_problem(msg)
        check("tool-choice-none", problem is None, (problem + "; " if problem else "") + "content=%r" % ((msg.get("content") or "")[:160],))
    except Exception as e:
        check("tool-choice-none", False, repr(e))

    # 6 reasoning field present at default effort
    try:
        r, dt = post({"messages": [{"role": "user", "content": "Is 221 prime? Answer yes or no with the factorisation."}], "max_tokens": 1500})
        msg = r["choices"][0]["message"]
        rc = msg.get("reasoning_content") or msg.get("reasoning") or ""
        check("thinking", bool(rc) and "13" in (msg.get("content") or ""), "reasoning %d chars; content=%r" % (len(rc), (msg.get("content") or "")[:100]))
    except Exception as e:
        check("thinking", False, repr(e))

    # 7 vision: the answer must have the words of the headline in the image
    try:
        b64 = base64.b64encode(open(IMAGE, "rb").read()).decode()
        r, dt = post({"max_tokens": 600, "temperature": 0.2, "messages": [{"role": "user", "content": [
            {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + b64}},
            {"type": "text", "text": "Transcribe the main headline text in this image exactly."}]}]})
        ans = r["choices"][0]["message"].get("content") or ""
        problem = vision_problem(ans)
        check("vision", problem is None, (problem + "; " if problem else "") + "%.1fs %r" % (dt, ans[:160]))
    except Exception as e:
        check("vision", False, repr(e))

    # 8 (separate from the checks above) the tool call, streamed through the bridge
    if BRIDGE != "-":
        try:
            calls, done = stream_tool_calls(request(BRIDGE, {"messages": WEATHER, "tools": TOOLS, "max_tokens": 1500, "stream": True}))
            problem = tool_call_problem(calls) or (None if done else "the stream did not end with [DONE]")
            check("bridge-stream-tool-call", problem is None, (problem + "; " if problem else "") + json.dumps(calls)[:200])
        except Exception as e:
            check("bridge-stream-tool-call", False, repr(e))

    print("SMOKE " + ("FAILED: " + ",".join(fails) if fails else "OK"))
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
