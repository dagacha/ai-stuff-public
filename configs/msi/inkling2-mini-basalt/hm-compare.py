#!/usr/bin/env python3
"""Compares two tool-eval-bench logs scenario by scenario (points of each trial).
usage: hm-compare.py A.log B.log"""
import collections, json, sys


def load(path):
    points = collections.defaultdict(list); titles = {}
    for line in open(path):
        if '"scenario_result"' not in line and '"scenario_start"' not in line:
            continue
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e["event"] == "scenario_start":
            titles[e["scenario_id"]] = e["title"]
        else:
            points[e["scenario_id"]].append(e["points"])
    return points, titles


a, titles = load(sys.argv[1]); b, _ = load(sys.argv[2])
print("id    A   B   title")
for k in sorted(titles):
    print(k, a[k], b[k], titles[k])
print("sum", sum(map(sum, a.values())), sum(map(sum, b.values())))
