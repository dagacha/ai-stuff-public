#!/usr/bin/env python3
"""RAW ATTEMPT COUNTS of the pi-in-the-loop VulcanBench runs (reads ~/VulcanBench-main/runs/*/summary.json).

These are not final suite results. Each line pools every attempt since SINCE with the same suite and
model, so two runs of one suite are added together. A single-task rerun (--task) has no suite: it is
under "?", and the first attempt stays in its suite line. For a final result, start from one suite run
and replace the tasks that were run again (the report lists them).
usage: vstatus.py [SINCE_ISO=2026-11-18T22:28] [-v]"""
import collections, glob, json, os, sys

since = next((a for a in sys.argv[1:] if not a.startswith("-")), "2026-11-18T22:28")
verbose = "-v" in sys.argv
os.chdir(os.path.expanduser("~/VulcanBench-main/runs"))
rows = collections.defaultdict(list)
print(f"raw attempt counts since {since} (not final suite results; reruns are under suite '?')")
for p in glob.glob("*/summary.json"):
    try:
        d = json.load(open(p))
    except Exception:
        continue
    if d.get("started_at", "") < since or not d["model"].startswith("pi:"):
        continue
    rows[(d.get("suite") or "?", d["model"].split("/")[-1])].append(d)
for (s, m), L in sorted(rows.items()):
    f = [x["scores"]["functional"] or 0 for x in L]
    tok = sum(x["tokens"]["completion"] for x in L)
    rea = sum(x["tokens"].get("reasoning_output") or 0 for x in L)
    dur = sum(x.get("duration_s") or 0 for x in L)
    turns = sum(x.get("steps") or 0 for x in L)
    unfinished = sum(1 for x in L if not x.get("finished"))
    print(f"{s:4s} {m:24s} n={len(L):2d} pass={sum(1 for v in f if v == 1):2d} mean={sum(f) / len(f):.3f} "
          f"turns={turns} ctok={tok} reasoning={rea} min={dur / 60:.0f} unfinished={unfinished}")
    fails = sorted(x["task_id"] + ("*" if not x.get("finished") else "") for x in L if x["scores"]["functional"] != 1)
    print("     not passed:", " ".join(fails)[:600])
    if verbose:
        for x in sorted(L, key=lambda x: x["started_at"]):
            print(f"       {x['task_id']:42s} f={x['scores']['functional']} turns={x.get('steps')} "
                  f"ctok={x['tokens']['completion']} s={x.get('duration_s'):.0f}")
