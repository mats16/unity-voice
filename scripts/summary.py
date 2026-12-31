import json
import math
import statistics
import sys
from collections import defaultdict
from pathlib import Path


def report(label, groups):
    print(label, "model effort prompt n pass errors median p95 min max")
    for (model, effort, prompt), rows in sorted(groups.items()):
        ok = [r for r in rows if "error" not in r]
        actual = "glm-5.3-flash" if model == "system.ai.glm-5-3-flash" else model
        assert all(r["text"] and r["tokens"] > 0 and r["actualModel"] in {model, actual}
                   and (not effort or r.get("actualEffort") == effort) for r in ok)
        ms = sorted(r["ms"] for r in ok)
        stats = [statistics.median(ms), ms[math.ceil(len(ms)*.95)-1], min(ms), max(ms)] if ms else []
        print(model, effort or "default", prompt, len(rows), sum(r["pass"] for r in ok), len(rows)-len(ok), *stats)


combined = defaultdict(list)
common = defaultdict(list)
sizes = {"xml.jsonl": 14, "xml-validation.jsonl": 8, "xml-effort.jsonl": 8,
         "xml-challenge.jsonl": 10, "xml-argon.jsonl": 14}
experiments = {"markup-common.jsonl": (16, 22), "markup-repairs.jsonl": (24, 12), "markup-final.jsonl": (4, 56),
               "markup-holdout.jsonl": (5, 12), "markup-regression.jsonl": (3, 32),
               "effort-cost.jsonl": (25, 32)}
for path in map(Path, sys.argv[1:]):
    groups = defaultdict(list)
    with path.open() as file:
        for line in file:
            row = json.loads(line)
            prompt = row.get("prompt", "legacy")
            if "markup" in row:
                prompt += "/" + row["markup"]
            key = row["model"], row["effort"], prompt
            groups[key].append(row)
            if path.name in ("xml.jsonl", "xml-validation.jsonl"):
                common[key].append(row)
            if path.name in sizes:
                combined[key].append(row)
    assert groups, path
    if path.name in experiments:
        configs, cases = experiments[path.name]
        inputs = {r["input"] for r in next(iter(groups.values()))}
        assert len(groups) == configs and len(inputs) == cases
        assert all(len(rows) == cases and {r["input"] for r in rows} == inputs for rows in groups.values())
    else:
        for rows in groups.values():
            assert sorted(r["trial"] for r in rows) == list(range(sizes.get(path.name, len(rows))))
    report(path, groups)
for count, source in [(22, common), (32, combined)]:
    matched = {key: rows for key, rows in source.items() if len(rows) == count}
    if matched:
        inputs = [set(r["input"] for r in rows) for rows in matched.values()]
        assert all(items == inputs[0] and len(items) == count for items in inputs)
        report(f"combined {count}", matched)
