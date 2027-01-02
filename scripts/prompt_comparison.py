"""Recount the paired prompt studies without inference."""
import json
from argparse import ArgumentParser
from collections import Counter
from pathlib import Path
from statistics import mean


def report(name, pairs):
    old = sum(pair['old']['pass'] for pair in pairs)
    new = sum(pair['new']['pass'] for pair in pairs)
    gained = sum(pair['new']['pass'] and not pair['old']['pass'] for pair in pairs)
    lost = sum(pair['old']['pass'] and not pair['new']['pass'] for pair in pairs)
    assert new - old == gained - lost
    tokens = [mean(pair[version]['inputTokens'] for pair in pairs) for version in ('old', 'new')]
    print(name, len(pairs), old, new, gained, lost, *(f'{value:.1f}' for value in tokens))


parser = ArgumentParser(description=__doc__)
if not __debug__:
    parser.error('Run without -O so the study checks are enabled.')
parser.add_argument('--retuned', action='store_true', help='Check the second study against the first and report it')
results = Path(__file__).resolve().parents[1] / 'Results'
with (results / 'prompt-comparison.jsonl').open() as source:
    previous = list(map(json.loads, source))
with (results / 'prompt-retuned.jsonl').open() as source:
    retuned = list(map(json.loads, source))
assert len(previous) == len(retuned)
for index, (prior, pair) in enumerate(zip(previous, retuned)):
    assert pair['index'] == index
    for study in (prior, pair):
        for version in ('old', 'new'):
            assert isinstance(study[version]['pass'], bool), (index, version)
    for key in ('index', 'suite', 'scenario', 'group', 'locale', 'target', 'words', 'facts', 'model', 'effort', 'judge'):
        assert pair.get(key) == prior.get(key), (pair['index'], key)
    assert pair['first'] != prior['first']
    assert pair['control'] == ('original' if pair['suite'] == 'dictation' else 'first-revision')
rows = retuned if parser.parse_args().retuned else previous
if rows is retuned:
    print('old = original for dictation, first revision otherwise; new = retuned')
assert len(rows) == 2100
assert len({(pair['suite'], pair['scenario'], pair['locale'], pair.get('target')) for pair in rows}) == len(rows)
assert {pair['scenario'] for pair in rows if pair['suite'] == 'dictation'} == set(range(516)) - set(range(48, 84))
assert Counter((pair['locale'][:2], pair['target'][:2]) for pair in rows if pair['suite'] == 'translation') == {
    (source, target): 110 for source in ('ja', 'en', 'zh') for target in ('ja', 'en', 'zh') if source != target
}
sources = {}
for pair in rows:
    if pair['suite'] == 'translation':
        key = pair['scenario'], pair['locale']
        sample = pair['words'], pair['facts']
        assert sources.setdefault(key, sample) == sample
assert len(sources) == 330
print('suite n old new gained lost old_input new_input')
report('translation-recorded', [pair for pair in rows if pair['suite'] == 'translation'])


translations = {pair['index']: pair for pair in rows if pair['suite'] == 'translation'}
pending = set(translations)
uncertain = set()
blind = []
unique = 0
with (results / 'translation-adjudications.jsonl').open() as source:
    for review in map(json.loads, source):
        assert review['criterion'].strip() and len(review['targets']) == 2
        assert len({translations[target['index']]['scenario'] for target in review['targets']}) == 1
        for target in review['targets']:
            index = target['index']
            pending.remove(index)
            pair = translations[index]
            assert (review['source'], review['words'], target['target']) == (pair['locale'], pair['words'], pair['target'])
            items = [study[index][version] for study in (previous, retuned) for version in ('old', 'new')]
            answers = {answer['text']: answer for answer in target['answers']}
            grades = {text: answer['grade'] for text, answer in answers.items()}
            assert len(grades) == len(target['answers']) and grades.keys() == {item['text'] for item in items}, index
            assert set(grades.values()) <= {'pass', 'fail', 'uncertain'}
            if set(grades.values()) != {'pass'}:
                assert target['reason'].strip(), index
            if 'uncertain' in grades.values():
                uncertain.add(index)
            unique += len(grades)
            original = {}
            for version in ('old', 'new'):
                answer = answers[pair[version]['text']]
                grade = answer.get('blindGrade', answer['grade'])
                assert grade in ('pass', 'fail', 'uncertain')
                original[version] = {**pair[version], 'pass': grade == 'pass'}
            blind.append(original)
            for item in items:
                item['pass'] = grades[item['text']] == 'pass'
assert not pending and unique == 1760
report('translation-blind', blind)
print('translation-uncertain indices:', sorted(uncertain))
report('translation-resolved', [pair for index, pair in translations.items() if index not in uncertain])
for suite, count in [('dictation', 480), ('translation', 660), ('composition', 480), ('slack', 480)]:
    pairs = [pair for pair in rows if pair['suite'] == suite]
    assert Counter(pair['first'] for pair in pairs) == {'old': count // 2, 'new': count // 2}
    model = 'system.ai.gpt-6-luna' if suite in ('dictation', 'translation') else 'system.ai.gpt-6-2-sol'
    for pair in pairs:
        assert pair['model'] == model and pair['effort'] == ('low' if suite == 'slack' else 'medium')
        if suite != 'dictation':
            assert pair['judge'] != model and pair['facts']
        if pair['old']['text'] == pair['new']['text']:
            assert pair['old']['pass'] == pair['new']['pass']
        for version in ('old', 'new'):
            item = pair[version]
            assert item['text'].strip()
            assert 0 <= item['cachedTokens'] <= item['inputTokens'] < item['totalTokens']
    report(suite, pairs)
    if suite == 'composition':
        orders = [pair for pair in pairs if 'A-7720' in pair['words']]
        assert len(orders) == 24
        report('  order-number', orders)
        report('  other', [pair for pair in pairs if 'A-7720' not in pair['words']])
    for language in ('ja', 'en', 'zh'):
        report('  ' + language, [pair for pair in pairs if pair['locale'].startswith(language)])
    for group in sorted({pair['group'] for pair in pairs}):
        report('  ' + group, [pair for pair in pairs if pair['group'] == group])
    for first in ('old', 'new'):
        report('  ' + first + '-first', [pair for pair in pairs if pair['first'] == first])
for version in ('old', 'new'):
    print(version, 'input', sum(pair[version]['inputTokens'] for pair in rows),
          'total', sum(pair[version]['totalTokens'] for pair in rows))
