#!/usr/bin/env python3
"""Tests for the checks of smoke.py. No server: the test reads the check functions from the source file.
usage: test-smoke.py
"""
import ast, json, pathlib, sys

SRC = pathlib.Path(__file__).resolve().parent / "smoke.py"
WANT = ("tool_call_problem", "no_tools_problem", "vision_problem", "stream_tool_calls")
ns = {"json": json}
for node in ast.parse(SRC.read_text(encoding="utf-8")).body:
    names = [t.id for t in getattr(node, "targets", []) if isinstance(t, ast.Name)]
    if (isinstance(node, ast.FunctionDef) and node.name in WANT) or any(n.isupper() and n.startswith("VISION") for n in names):
        exec(compile(ast.Module([node], []), str(SRC), "exec"), ns)
missing = [w for w in WANT if w not in ns]
if missing:
    sys.exit("FAIL smoke.py has no " + ", ".join(missing))


def call(args, id="call_1", name="get_weather"):
    return {"id": id, "type": "function", "function": {"name": name, "arguments": args}}


fails = 0


def check(name, ok):
    global fails
    print(("  ok   " if ok else "  FAIL ") + name)
    fails += not ok


P = ns["tool_call_problem"]
check("tool call: Lisbon with an ID passes", P([call('{"city": "Lisbon"}')]) is None)
check("tool call: 'Lisbon, Portugal' passes", P([call('{"city": "Lisbon, Portugal"}')]) is None)
check("tool call: the wrong city fails", P([call('{"city": "Madrid"}')]) is not None)
check("tool call: a null city fails", P([call('{"city": null}')]) is not None)
check("tool call: no ID fails", P([call('{"city": "Lisbon"}', id="")]) is not None and P([call('{"city": "Lisbon"}', id=None)]) is not None)
check("tool call: arguments that do not parse fail", P([call('{"city": "Lis')]) is not None)
check("tool call: another function fails", P([call('{"city": "Lisbon"}', name="get_time")]) is not None)
check("tool call: no call fails", P([]) is not None)
check("tool call: two calls fail", P([call('{"city": "Lisbon"}'), call('{"city": "Lisbon"}', id="call_2")]) is not None)

N = ns["no_tools_problem"]
check("tool_choice none: text and no calls passes", N({"content": "I cannot look that up.", "tool_calls": None}) is None)
check("tool_choice none: an empty answer fails", N({"content": "", "tool_calls": None}) is not None and N({"content": None}) is not None)
check("tool_choice none: a structured call fails", N({"content": "x", "tool_calls": [call('{"city": "Lisbon"}')]}) is not None)

V = ns["vision_problem"]
check("vision: the headline passes", V("ThinkingCap + FP8 quantization + MTP decoding runs 5–7× faster") is None)
check("vision: a refusal fails", V("I cannot see the image.") is not None)
check("vision: an empty answer fails", V("") is not None)

S = ns["stream_tool_calls"]
lines = [
    'data: {"choices": [{"delta": {"role": "assistant", "content": ""}}]}',
    '',
    'data: {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "call_9", "type": "function", "function": {"name": "get_weather", "arguments": ""}}]}}]}',
    'data: {"choices": [{"delta": {"tool_calls": [{"index": 0, "function": {"arguments": "{\\"city\\": \\"Lis"}}]}}]}',
    'data: {"choices": [{"delta": {"tool_calls": [{"index": 0, "function": {"arguments": "bon\\"}"}}]}}]}',
    'data: {"choices": [{"delta": {}, "finish_reason": "tool_calls"}]}',
    'data: {"choices": [], "usage": {"completion_tokens": 20}}',
    'data: [DONE]',
]
calls, done = S(lines)
check("stream: the pieces make one complete call", done and P(calls) is None and calls[0]["id"] == "call_9")
calls, done = S(lines[:-1])
check("stream: no [DONE] is reported", not done)
calls, done = S([l.encode() for l in lines])
check("stream: byte lines work", done and P(calls) is None)

print("ALL OK" if not fails else "%d FAILED" % fails)
sys.exit(1 if fails else 0)
