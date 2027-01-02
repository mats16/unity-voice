"""Count only explicit substitutions. Review intent, abstentions and errors in the printed replies."""
import argparse
import json
from pathlib import Path
from statistics import median


def report(path, repeats):
    rows = [json.loads(line) for line in Path(path).read_text().splitlines()]
    arms = ("field", "terms", "ocr", "crop", "window")
    expected = {(i, arm) for i in range(12) for arm in (arms if i < 10 else arms[:2])}
    table = {(r["id"], r["arm"]): r for r in rows}
    if table.keys() != expected or len(rows) != len(expected):
        raise ValueError("Expected five conditions per thread and two per channel. Check routing and missing rows.")
    model, = {(r["model"], r["effort"]) for r in rows}
    for (i, _), row in table.items():
        if row["field"] != ("thread" if i < 10 else "channel") or row["words"] != table[i, "field"]["words"]:
            raise ValueError(f"Inconsistent field or transcript for {i}")
    print(*model)
    for arm in arms:
        replies = [table[i, arm] for i in range(10)]
        text = [r["text"] for r in replies]
        targets = [("火曜", "15時"), ("木曜", "11時"), ("qa-west",), ("fix/iris",), ("Reed",), ("齋藤",)]
        matches = [all(term in reply for term in terms) for reply, terms in zip(text, targets)]
        print(arm, "references", sum(matches[:4]), "names", sum(matches[4:]),
              "median tokens", median(r["tokens"] for r in replies),
              "median ms", median(r["milliseconds"] for r in replies))
    if repeats and model == ("system.ai.glm-5-3-flash", "low"):
        extra = [json.loads(line) for line in Path(repeats).read_text().splitlines()]
        if len(extra) != 20 or any((r["model"], r["effort"]) != model for r in extra):
            raise ValueError("Expected two GLM repetitions of two names in five conditions")
        for arm in arms:
            correct = unchanged = 0
            for i, original, target in [(4, "リード", "Reed"), (5, "さいとう", "齋藤")]:
                group = [table[i, arm]] + [r for r in extra if r["id"] == i and r["arm"] == arm]
                if len(group) != 3 or len({r["words"] for r in group}) != 1:
                    raise ValueError("Inconsistent name repetitions")
                correct += sum(target in r["text"] for r in group)
                unchanged += sum(original in r["text"] and target not in r["text"] for r in group)
            print(arm, "correct", correct, "unchanged", unchanged, "other", 6 - correct - unchanged)
    for i in range(12):
        print(i, " | ".join(table[i, arm]["text"].replace("\n", " / ") for arm in arms if (i, arm) in table))


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("results", nargs="+")
parser.add_argument("--glm-recheck")
args = parser.parse_args()
for filename in args.results:
    report(filename, args.glm_recheck)
