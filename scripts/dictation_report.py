"""Check the app benchmark and estimate DBU per 1,000 requests at the Dec 31, 2026 rates."""
import json
import sys
from pathlib import Path
from statistics import mean, median


def report(rows, rates):
    input_rate, output_rate, cache_rate = rates
    completed = [row for row in rows if 'error' not in row]
    for row in completed:
        assert row['text'] and not row.get('cacheWriteTokens')
        assert 0 <= row.get('cachedTokens', 0) <= row['inputTokens']
        extra = row['totalTokens'] - row['inputTokens'] - row['outputTokens']
        assert row['outputTokens'] > 0 and extra in (0, row.get('reasoningTokens', 0))
    counts = [sum(row['match'] for row in completed if row['trial'] == trial) for trial in range(5)]
    costs = []
    uncached = []
    for trial in range(5):
        batch = [row for row in completed if row['trial'] == trial]
        cold = mean(row['inputTokens'] * input_rate + (row['totalTokens'] - row['inputTokens']) * output_rate
                    for row in batch)
        discount = mean(row.get('cachedTokens', 0) for row in batch) * (input_rate - cache_rate)
        costs.append((cold - discount) / 1000)
        uncached.append(cold / 1000)
    print(f'{sum(counts)}/{len(rows)} {counts} errors={len(rows)-len(completed)} '
          f'DBU/1k={median(costs):.3f} ({min(costs):.3f}..{max(costs):.3f}) '
          f'no-cache={median(uncached):.3f} ({min(uncached):.3f}..{max(uncached):.3f})')


rates = {('system.ai.gpt-6-luna', 'medium'): (1.429, 7.143, .143),
         ('glm-5.3-flash', 'low'): (2.143, 7.143, .429)}
records = [json.loads(line) for line in Path(sys.argv[1]).read_text().splitlines()]
assert len(records) == 480 and all(row['variant'] == 'app' for row in records)
for key, prices in rates.items():
    rows = [row for row in records if (row['model'], row['effort']) == key]
    assert {(row['id'], row['trial']) for row in rows} == {(index, trial) for index in range(48) for trial in range(5)}
    for language in ['ja', 'en', 'zh', 'all']:
        selected = [row for row in rows if language == 'all' or row['locale'].startswith(language)]
        assert len(selected) == (240 if language == 'all' else 80)
        print(key[0], language, end=' ')
        report(selected, prices)
