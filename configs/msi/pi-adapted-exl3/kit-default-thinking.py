#!/usr/bin/env python3
"""Add --default_thinking {on,off} to the EXL3 deployment kit's serve_openai.py (idempotent).

Default stays "on" (unchanged behaviour). With "off", a request that says nothing about thinking renders
with enable_thinking=False; a request that asks for it (enable_thinking true, thinking.type enabled, or an
explicit non-off reasoning effort) still gets thinking. Needed for the pi-adapted Qwen3.8 lane, which was
trained and evaluated with thinking off.

This script is also the upgrade for a kit that already has an older compatibility patch
(prepare-kit.sh cannot do that: it applies deployment-kit-81ba06e.patch to a clean checkout only).
Run it again after each change to this script; each step applies one time. Test:
  python3 test-kit-thinking.py /path/to/kit/tools/serve_openai.py
usage: kit-default-thinking.py /path/to/kit/tools/serve_openai.py
"""
import os, shutil, sys

p = sys.argv[1]
s = open(p, encoding="utf-8", newline="").read()
before = s


def sub(old, new):
    global s
    assert s.count(old) == 1, (s.count(old), old[:70])
    s = s.replace(old, new)


# Step 1 (2026-11-20): --default_thinking.
if "_DEFAULT_THINKING" not in s:
    sub('_VALID_EFFORTS = {"low", "medium", "xhigh"}\n',
        '_VALID_EFFORTS = {"low", "medium", "xhigh"}\n'
        '# Thinking mode for requests that do not mention thinking at all (--default_thinking).\n'
        '_DEFAULT_THINKING = True\n')
    sub('''    enable_thinking = body.get("enable_thinking",
                               kwargs.get("enable_thinking", True))
''', '''    explicit = "enable_thinking" in body or "enable_thinking" in kwargs
    enable_thinking = body.get("enable_thinking",
                               kwargs.get("enable_thinking", _DEFAULT_THINKING))
''')
    sub('''    elif ttype in {"enabled", "on", "true"}:
        enable_thinking = True
''', '''    elif ttype in {"enabled", "on", "true"}:
        enable_thinking = True
    explicit = explicit or bool(ttype)
''')
    sub('''    if effort is None:
        effort = kwargs.get("reasoning_effort", "low")
''', '''    if effort is None:
        effort = kwargs.get("reasoning_effort")
    asked_effort = effort is not None
    if effort is None:
        effort = "low"
''')
    sub('''        if effort not in _VALID_EFFORTS:
            effort = "low"
    return bool(enable_thinking), effort
''', '''        if effort not in _VALID_EFFORTS:
            effort = "low"
        # Default-off servers still think when the client names an effort without an on/off switch.
        if asked_effort and not explicit:
            enable_thinking = True
    return bool(enable_thinking), effort
''')
    sub('''    global _ALLOW_IMAGE_URLS, _IMAGE_MAX_BYTES, _IMAGE_MAX_PIXELS
''', '''    global _ALLOW_IMAGE_URLS, _IMAGE_MAX_BYTES, _IMAGE_MAX_PIXELS, _DEFAULT_THINKING
''')
    sub('''    args = ap.parse_args()
''', '''    ap.add_argument("--default_thinking", choices = ["on", "off"], default = "on",
                    help = "thinking mode when a request does not mention thinking "
                           "(off for models trained without it, e.g. the pi-adapted lane)")
    args = ap.parse_args()
    _DEFAULT_THINKING = args.default_thinking == "on"
''')

# Step 2 (2026-11-20, PR #147 review): only a thinking.type that the server knows as on or off is an
# explicit switch. An unknown type (for example "auto") must not stop a valid effort from turning
# thinking on.
if "    explicit = explicit or bool(ttype)\n" in s:
    sub('''    if ttype in _EFFORT_OFF:
        enable_thinking = False
    elif ttype in {"enabled", "on", "true"}:
        enable_thinking = True
    explicit = explicit or bool(ttype)
''', '''    if ttype in _EFFORT_OFF:
        enable_thinking = False
        explicit = True
    elif ttype in {"enabled", "on", "true"}:
        enable_thinking = True
        explicit = True
''')

# Step 3 (2026-11-20, PR #147 review, round 2): only a known effort or alias is a request for
# thinking. An empty string, spaces, or an unknown word keep the default thinking mode.
if "asked_effort = asked_effort and effort in _VALID_EFFORTS" not in s:
    sub('    asked_effort = effort is not None\n',
        '    asked_effort = effort is not None and str(effort).strip() != ""\n')
    sub('''        effort = _EFFORT_ALIASES.get(effort, effort)
        if effort not in _VALID_EFFORTS:
            effort = "low"
''', '''        effort = _EFFORT_ALIASES.get(effort, effort)
        asked_effort = asked_effort and effort in _VALID_EFFORTS
        if effort not in _VALID_EFFORTS:
            effort = "low"
''')

if s == before:
    print("already patched"); sys.exit(0)
compile(s, p, "exec")   # never install a file that does not parse
# Write a temporary file next to the target and rename it: the kit file is always complete.
tmp = f"{p}.tmp.{os.getpid()}"
try:
    with open(tmp, "w", encoding="utf-8", newline="") as f:
        f.write(s)
        f.flush(); os.fsync(f.fileno())
    shutil.copymode(p, tmp)
    os.replace(tmp, p)
finally:
    if os.path.exists(tmp):
        os.remove(tmp)
print("patched")
