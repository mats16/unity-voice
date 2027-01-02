"""Rebuild the CSV and print the Markdown table from the December 2026 run."""
from collections import defaultdict
import csv
import json
import math
from pathlib import Path
from statistics import mean, median

from effort_bench import models

# Standard DBU/M input, output, cache read from the linked price sheets,
# then multipliers for Dec 31 and after all announced promotions expire.
rates = {
    "gpt-6-luna": ("GPT-6 Luna", 1.429, 7.143, .143, 1, 1),
    "claude-haiku-5-5": ("Claude Haiku 5.5", 1.429, 7.143, .143, 1, 1),
    "glm-5-3-flash": ("GLM 5.3 Flash", 2.143, 7.143, .429, 1, 1),
    "gemini-3-8-flash": ("Gemini 3.8 Flash", 10.714, 53.571, 1.071, 1, 2),
    "gemini-3-7-flash": ("Gemini 3.7 Flash", 10.714, 53.571, 1.071, 1, 2),
    "gemini-3-5-flash": ("Gemini 3.5 Flash", 26.786, 160.714, 2.679, .8, 1),
    "gemini-4-hydrogen": ("Gemini 4 Hydrogen", 26.786, 133.929, 1.339, .8, 1),
    "gemini-4-argon": ("Gemini 4 Argon", 71.429, 357.143, 3.571, 1, 1),
}

source = Path("Results/effort-cost.jsonl")
groups = defaultdict(list)
with source.open() as file:
    for r in map(json.loads, file):
        assert r["prompt"] == "en" and r["markup"] == "plainFinal"
        groups[r["model"], r["effort"]].append(r)
assert rates.keys() == models.keys()
assert set(groups) == {("system.ai." + m, e) for m in models for e in models[m]}
inputs = {r["input"] for r in next(iter(groups.values()))}
assert len(inputs) == 32

table = []
for model, (name, price_in, price_out, price_cache, now, later) in rates.items():
    for effort in models[model]:
        requested = "system.ai." + model
        rows = groups[requested, effort]
        assert len(rows) == 32 and {r["input"] for r in rows} == inputs
        ok = [r for r in rows if "error" not in r]
        for r in ok:
            assert r["actualEffort"] == effort and r["text"]
            assert r["actualModel"] == (requested if model != "glm-5-3-flash" else "glm-5.3-flash")
            assert 0 <= r.get("cachedTokens", 0) <= r["inputTokens"] and not r.get("cacheWriteTokens")
            # Some models count reasoning in output_tokens, others only in total_tokens.
            extra = r["totalTokens"] - r["inputTokens"] - r["tokens"]
            assert extra in (0, r.get("reasoningTokens", 0)) and r["tokens"] > 0
        ms = sorted(r["ms"] for r in ok)
        prompt = mean(r["inputTokens"] for r in ok)
        cached = mean(r.get("cachedTokens", 0) for r in ok)
        output = mean(r["totalTokens"] - r["inputTokens"] for r in ok)
        dbu = ((prompt - cached) * price_in + cached * price_cache + output * price_out) / 1000
        table.append([name, effort, sum(r["pass"] for r in ok), len(rows) - len(ok),
                      f"{median(ms)/1000:.3f}", f"{ms[math.ceil(.95 * len(ms))-1]/1000:.3f}",
                      f"{dbu*now*.07:.4f}", f"{dbu*later*.07:.4f}", f"{dbu*now:.4f}",
                      f"{dbu*later:.4f}", f"{prompt:.2f}", f"{cached:.2f}", f"{output:.2f}"])

headers = ["モデル", "effort", "合格数（32件中）", "通信等の失敗数", "中央値（秒）", "p95（秒）",
           "12月31日 USD/千件", "割引終了後 USD/千件", "12月31日 DBU/千件", "割引終了後 DBU/千件",
           "平均入力トークン", "うちキャッシュ読取", "平均出力トークン（推論込）"]
with source.with_suffix(".csv").open("w", encoding="utf-8-sig", newline="") as file:
    csv.writer(file).writerows([headers, *table])
print("| モデル | effort | 合格 | 通信等の失敗 | 中央値 (秒) | p95 (秒) | 12/31 (USD) | 割引終了後 (USD) |")
print("|---|---|---:|---:|---:|---:|---:|---:|")
for name, effort, passed, *stats in table:
    print(f"| {name} | {effort} | {passed}/32 |", " | ".join(map(str, stats[:5])), "|")
