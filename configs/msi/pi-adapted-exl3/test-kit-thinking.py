#!/usr/bin/env python3
"""Control matrix for _template_controls in the kit's serve_openai.py. No GPU and no kit imports:
the test reads the function and its constants from the source file.
usage: test-kit-thinking.py /path/to/kit/tools/serve_openai.py
"""
import ast, sys

src = open(sys.argv[1], encoding="utf-8").read()
ns = {}
for node in ast.parse(src).body:
    names = [t.id for t in getattr(node, "targets", []) if isinstance(t, ast.Name)]
    if (isinstance(node, ast.Assign) and any(n.startswith(("_EFFORT", "_VALID_EFFORTS", "_DEFAULT_THINKING")) for n in names)) \
            or (isinstance(node, ast.FunctionDef) and node.name == "_template_controls"):
        exec(compile(ast.Module([node], []), sys.argv[1], "exec"), ns)

ON, OFF = True, False
CASES = [  # (server default, request body, expected (thinking, effort), name)
    (OFF, {}, (False, "low"), "nothing about thinking"),
    (OFF, {"enable_thinking": True}, (True, "low"), "enable_thinking true"),
    (OFF, {"chat_template_kwargs": {"enable_thinking": True}}, (True, "low"), "kwargs enable_thinking true"),
    (OFF, {"thinking": {"type": "enabled"}}, (True, "low"), "thinking.type enabled"),
    (OFF, {"reasoning_effort": "xhigh"}, (True, "xhigh"), "effort only"),
    (OFF, {"reasoning": {"effort": "medium"}}, (True, "medium"), "reasoning.effort only"),
    (OFF, {"reasoning_effort": "none"}, (False, "low"), "effort none"),
    (OFF, {"enable_thinking": False, "reasoning_effort": "xhigh"}, (False, "xhigh"), "switch off wins over effort"),
    (OFF, {"thinking": {"type": "disabled"}, "reasoning_effort": "xhigh"}, (False, "xhigh"), "type disabled wins over effort"),
    (OFF, {"thinking": {"type": "auto"}}, (False, "low"), "unknown type alone keeps the default"),
    (OFF, {"thinking": {"type": "auto"}, "reasoning_effort": "xhigh"}, (True, "xhigh"), "unknown type does not block an effort"),
    (OFF, {"reasoning_effort": "high"}, (True, "xhigh"), "effort alias"),
    (OFF, {"reasoning_effort": ""}, (False, "low"), "empty effort keeps the default"),
    (OFF, {"reasoning_effort": "  "}, (False, "low"), "blank effort keeps the default"),
    (OFF, {"reasoning_effort": "turbo"}, (False, "low"), "unknown effort keeps the default"),
    (OFF, {"reasoning": {"effort": "turbo"}}, (False, "low"), "unknown reasoning.effort keeps the default"),
    (OFF, {"enable_thinking": True, "reasoning_effort": "turbo"}, (True, "low"), "switch on + unknown effort"),
    (ON, {}, (True, "low"), "default on: nothing about thinking"),
    (ON, {"reasoning_effort": "turbo"}, (True, "low"), "default on: unknown effort"),
    (ON, {"thinking": {"type": "auto"}}, (True, "low"), "default on: unknown type"),
    (ON, {"thinking": {"type": "disabled"}}, (False, "low"), "default on: type disabled"),
    (ON, {"enable_thinking": False}, (False, "low"), "default on: enable_thinking false"),
    (ON, {"reasoning_effort": "off"}, (False, "low"), "default on: effort off"),
]
fails = 0
for default, body, want, name in CASES:
    ns["_DEFAULT_THINKING"] = default
    got = ns["_template_controls"](body)
    ok = got == want
    fails += not ok
    print(f"  {'ok  ' if ok else 'FAIL'} {name}: {got}" + ("" if ok else f", expected {want}"))
print("all control cases passed" if not fails else f"{fails} case(s) FAILED")
sys.exit(1 if fails else 0)
