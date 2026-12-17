#!/usr/bin/env python3
"""Print the scores of tool-eval-bench result files, but only if each run is complete.

    teb-result.py KIND FILE [FILE ...]

Each FILE is the --json-file of ONE run without --trials. Exit status 1 if a file is not a
complete run. With more than one file, the last line is the mean of the final scores.

tool-eval-bench 2.5.1.dev14 can exit 0 with scenarios left out of the score: a timeout, a
connection error or a 5xx answer removes the scenario from the numerator and the denominator.
The score of such a run is not the score of the suite. A run with --trials N writes the scenario
results of the last trial only, so the earlier trials cannot be checked: use one run for each trial.
"""
import json
import sys

UNGRADED = {"timeout", "connection_error", "server_error", "evaluator_error"}


def problems(d):
    """The reasons why this result is not a complete run (an empty list: it is complete)."""
    if not isinstance(d, dict):
        return ["the file is not a JSON object"]
    if "error" in d:
        return ["the run stopped with an error: %s" % str(d["error"])[:200]]
    out = []
    if d.get("status") != "completed":
        out.append("status is %r" % d.get("status"))
    if d.get("trial_statistics"):
        out.append("a --trials run: only its last trial has scenario results")
    config, scores = d.get("config") or {}, d.get("scores") or {}
    want = config.get("scenario_ids") or []
    results = scores.get("scenario_results") or []
    got = [r.get("scenario_id") for r in results]
    if not want:
        out.append("no scenario list in config")
    if len(want) != config.get("scenario_count") or len(want) != d.get("total_scenarios"):
        out.append("scenario counts differ: %s ids, scenario_count %s, total_scenarios %s"
                   % (len(want), config.get("scenario_count"), d.get("total_scenarios")))
    if len(got) != len(set(got)):
        out.append("a scenario has more than one result")
    missing = sorted(set(want) - set(got))
    if missing:
        out.append("no result for %s" % ", ".join(missing))
    extra = sorted(set(got) - set(want), key=str)
    if extra:
        out.append("results for scenarios that are not in the run: %s" % ", ".join(map(str, extra)))
    if scores.get("excluded_scenarios"):
        out.append("excluded from the score: %s" % ", ".join(scores["excluded_scenarios"]))
    if scores.get("completion_rate", 100) != 100:
        out.append("completion rate %s%%" % scores["completion_rate"])
    ungraded = sorted(r.get("scenario_id") for r in results if r.get("failure_kind") in UNGRADED)
    if ungraded:
        out.append("not graded (timeout, connection, server or evaluator failure): %s" % ", ".join(ungraded))
    if not isinstance(d.get("final_score"), (int, float)):
        out.append("no final score")
    return out


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    kind, files = argv[1], argv[2:]
    finals, incomplete = [], False
    for n, path in enumerate(files, 1):
        name = "teb %s" % kind if len(files) == 1 else "teb %s trial %s" % (kind, n)
        try:
            with open(path) as f:
                d = json.load(f)
        except (OSError, ValueError) as e:
            print("%s: INCOMPLETE: cannot read %s: %s" % (name, path, e))
            incomplete = True
            continue
        why = problems(d)
        if why:
            print("%s: INCOMPLETE, the score is not used: %s" % (name, "; ".join(why)))
            incomplete = True
            continue
        finals.append(d["final_score"])
        print("%s: final %s deploy %s resp %s safety %s (%s scenarios, all graded)" % (
            name, d["final_score"], d.get("deployability"), d.get("responsiveness"),
            d.get("safety_warnings"), d["total_scenarios"]))
    if incomplete:
        return 1
    if len(files) > 1:
        print("teb %s: mean %.1f over %s trials (final scores %s)" % (
            kind, sum(finals) / len(finals), len(finals), ", ".join(map(str, finals))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
