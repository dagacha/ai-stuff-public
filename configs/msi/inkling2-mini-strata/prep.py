"""Builds the tokenizer folder for the Inkling pilot and prints Strata's own VRAM plan per context.
Run by fetch.sh with the control package's Python. INKLING_HOME sets the directory (default ~/inkling)."""
import os, sys
from pathlib import Path

I = Path(os.environ.get("INKLING_HOME") or Path.home() / "inkling")
C = I / "control"
sys.path.insert(0, str(C)); sys.path.insert(0, str(C / "tools"))
from strata_control import inkling_family as F, inkling_fit as fit
import inkling_tokenizer as T

for ctx in F.CONTEXTS:
    try:
        p = fit.place("SQ-20", 31.8, 52.0, False, ctx, True)
        print(ctx, fit.mode(p), {k: (round(v, 2) if isinstance(v, float) else v) for k, v in p.items()})
    except Exception as e:
        print(ctx, "ERR", e)
out = I / "tokenizer"
out.mkdir(exist_ok=True)
if not T.convert_files(I / "model/tokenizer.json", I / "model/chat_template.jinja", out):
    sys.exit("tokenizer conversion failed")
print("tokenizer:", sorted(p.name for p in out.iterdir()))
