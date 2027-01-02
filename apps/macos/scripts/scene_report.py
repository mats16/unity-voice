import json
from pathlib import Path
import sys


def layout(sample, text):
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    if sample == 0:
        return (len(lines) >= 3 and lines[0].rstrip("、。") == "田中様"
                and lines[-1].startswith("よろしく"))
    if sample == 1:
        return len(lines) == 1
    if sample == 2:
        return any(line.startswith(("一方", "来月")) for line in lines[1:])
    return any("Atlas" in line and any("承認" in other for other in lines[i+1:])
               for i, line in enumerate(lines))


def read_rows(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines()]


def preserved(sample, text):
    required, excluded = [
        (["田中様", "資料", "添付", "金曜", "15時", "確認", "よろしく"], ["えっと"]),
        (["ごめん", "10分", "先に", "会議室", "B"], ["A"]),
        (["前月比", "12", "新規契約", "解約率", "3", "来月", "継続率"], []),
        (["Atlas", "金曜", "承認", "まだ送らない"], ["木曜"]),
    ][sample]
    return all(word in text for word in required) and not any(word in text for word in excluded)


decisions, outputs = map(read_rows, sys.argv[1:])
labels = ["mail", "chat", "document", "unknown"]
methods = [key for key in decisions[0] if key not in ("id", "expected")] if decisions else []
if sorted(d["id"] for d in decisions) != list(range(12)) or any(
    sum(d["expected"] == label for d in decisions) != 3 for label in labels
):
    raise ValueError("Expected three screens per class")
results = {(r["sample"], r["trial"], r["scene"]): r["text"] for r in outputs}
keys = {(s, t, label) for s in range(4) for t in range(3) for label in labels}
if results.keys() != keys or len(outputs) != len(keys) or not all(results.values()):
    raise ValueError("Missing, empty or duplicate generation")

for method in methods:
    correct = wrong = abstained = false_positive = 0
    for label in labels:
        choices = [d[method]["choice"] for d in decisions if d["expected"] == label]
        if not set(choices) <= set(labels):
            raise ValueError("Invalid choice")
        if label == "unknown":
            false_positive = len(choices) - choices.count("unknown")
        else:
            correct += choices.count(label)
            abstained += choices.count("unknown")
            wrong += len(choices) - choices.count(label) - choices.count("unknown")
        print(method, label, choices)
    print(method, "correct", correct, "wrong", wrong, "abstained", abstained, "false positives", false_positive)

for sample in range(4):
    for scene in labels:
        texts = [results[sample, t, scene] for t in range(3)]
        print(sample, scene, "layout", sum(layout(sample, v) for v in texts),
              "content checks", sum(preserved(sample, v) for v in texts))

for method in ["baseline", *methods, "oracle"]:
    counts = []
    for trial in range(3):
        hits = 0
        for d in decisions:
            if d["expected"] == "unknown":
                continue
            sample = labels.index(d["expected"])
            if method == "baseline":
                scene = "unknown"
            elif method == "oracle":
                scene = d["expected"]
            else:
                scene = d[method]["choice"]
            text = results[sample, trial, scene]
            hits += layout(sample, text) and preserved(sample, text)
        counts.append(hits)
    print(method, "layout and content checks out of 9 (responses reused by label)", counts)
