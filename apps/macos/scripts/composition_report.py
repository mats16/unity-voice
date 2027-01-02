"""Recalculate the four composition configurations from the saved, scored drafts."""
from argparse import ArgumentParser
from collections import defaultdict
import json
from math import ceil
from pathlib import Path
from statistics import mean, median

parser = ArgumentParser(description=__doc__)
parser.add_argument("--slack", action="store_true", help="Report synthetic Slack drafts with images")
source_path = Path("Results/slack-composition.jsonl" if parser.parse_args().slack else "Results/composition.jsonl")
rates = {"system.ai.gpt-6-1-terra": (14.286, 71.429, 0.714),
         "system.ai.gpt-6-2-sol": (28.571, 142.857, 1.429)}
groups = defaultdict(list)
with source_path.open() as source:
    for row in map(json.loads, source):
        if row["run"] == "effort":
            groups[row["model"], row["effort"]].append(row)

assert set(groups) == {(model, effort) for model in rates for effort in ("low", "medium")}
expected = {(scenario, language, trial) for scenario in range(16)
            for language in ("ja", "en", "zh") for trial in range(5)}
print("| モデル | 強さ | 日 | 英 | 中 | 合格 | 中央値 ms | p95 ms | 平均入力 | 平均出力 | DBU/千件 | USD/千件 |")
print("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
for (model, effort), rows in sorted(groups.items()):
    assert len(rows) == len(expected)
    assert {(row["scenario"], row["locale"][:2], row["trial"]) for row in rows} == expected
    assert all(row["variant"] == "revised" and row["text"].strip() and row["ms"] > 0 and
               0 <= row["cachedTokens"] <= row["inputTokens"] < row["totalTokens"] for row in rows)
    passed = [sum(row["pass"] for row in rows if row["locale"].startswith(language)) for language in ("ja", "en", "zh")]
    times = sorted(row["ms"] for row in rows)
    prompt = mean(row["inputTokens"] for row in rows)
    cached = mean(row["cachedTokens"] for row in rows)
    output = mean(row["totalTokens"] - row["inputTokens"] for row in rows)
    price_in, price_out, price_cache = rates[model]
    dbu = ((prompt - cached) * price_in + cached * price_cache + output * price_out) / 1000
    print(f"| {model}", effort, *passed, sum(passed), median(times), times[ceil(.95 * len(times)) - 1],
          f"{prompt:.2f}", f"{output:.2f}", f"{dbu:.4f}", f"{dbu * .07:.4f} |", sep=" | ")
