"""Score visible layout, separately from markup and content fidelity."""
import json
from pathlib import Path
import re
import sys


def layout(index, text):
    lines = [s.strip() for s in text.splitlines() if s.strip()]
    if not lines:
        return False
    if index in (0, 5, 12):  # two periods, multiple current statuses
        return len(lines) >= 4 and sum(s.startswith(("- ", "• ", "・")) for s in lines) >= 2
    if index in (2, 14):  # two sections with separate titles
        labels = ("今日の進捗", "明日の予定") if index == 2 else ("本日の対応", "次の確認")
        return all(any(s.strip("#* 。").removesuffix("です") == label for s in lines) for label in labels)
    if index in (6, 8):
        return sum(bool(re.match(r"^\d+[.、] ?", s)) for s in lines) == (2 if index == 6 else 3)
    if index == 9:
        return len(lines) >= 6 and sum(s.startswith(("- ", "• ", "・")) for s in lines) >= 4
    if index == 10:
        return lines[0] == "佐々木様" and lines[-1].startswith("よろしく")
    # Simple messages, review requests and comments should stay compact.
    return len(lines) == 1 and not lines[0].startswith(("#", "- ", "• ", "**"))


rows = [json.loads(line) for line in Path(sys.argv[1]).read_text().splitlines()]
case_ids = [15, 14, 12, 12, 13, 3, 5, 4, 6, 7, 0, 5, 15, 14, 12, 13]
indices = (6, 10, 11) if len(rows) == 3 else range(len(case_ids))
if [r["id"] for r in rows] != [case_ids[i] for i in indices]:
    raise ValueError("Expected the 16 cases or the 3 thread/mail rechecks in benchmark order")
for key in ("baseline", "coarse", "detail", "markdown", "routed"):
    missed = []
    for i, row in zip(indices, rows):
        if key == "routed" and row["predicted"] not in (row["field"], "unknown"):
            raise ValueError("A wrong prediction needs its own generation")
        column = key if key != "routed" else ("baseline" if row["predicted"] == "unknown" else "markdown")
        if not layout(i, row[column]):
            missed.append(i + 1)
    print(key, len(rows) - len(missed), "of", len(rows), "missed rows", missed)
