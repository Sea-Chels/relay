"""Scores every transcript file against FLEURS references. English: word error rate. Korean: character
error rate with spaces removed. Both systems and the references go through the same normalization."""
import re
import unicodedata

LANGS = {'en': 'clips/en_us/set.tsv', 'ko': 'clips/ko_kr/set.tsv'}
SYSTEMS = [('Apple', 'apple'), ('Cohere Nano, language given', 'cohere'), ('Cohere Nano, auto-detect', 'cohere-auto'), ('Cohere Nano 4-bit, language', 'cohere4')]


def normalize(text):
    text = unicodedata.normalize('NFKC', text).lower()
    text = ''.join(' ' if unicodedata.category(c).startswith('P') else c for c in text)
    return re.sub(r'\s+', ' ', text).strip()


def edits(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        prev, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (x != y))
    return row[-1]


def units(text, lang):
    return list(text.replace(' ', '')) if lang == 'ko' else text.split()


def stats(values):
    v = sorted(values)
    return v[len(v) // 2], v[int(len(v) * 0.9)]


for lang, tsv in LANGS.items():
    refs = [normalize(line.split('\t')[2]) for line in open(tsv).read().split('\n') if line]
    for label, prefix in SYSTEMS:
        hyps = [normalize(h) for h in open(f'{prefix}.{lang}.txt').read().split('\n')]
        assert len(hyps) == len(refs), (prefix, lang)
        errors = sum(edits(units(h, lang), units(r, lang)) for h, r in zip(hyps, refs))
        total = sum(len(units(r, lang)) for r in refs)
        rows = [line.split('\t') for line in open(f'{prefix}.{lang}.txt.ms').read().split('\n') if line]
        ms = [float(r[-2]) for r in rows]
        rtf = sum(float(r[-2]) / 1000 for r in rows) / sum(float(r[-1]) for r in rows)
        median, p90 = stats(ms)
        metric = 'CER' if lang == 'ko' else 'WER'
        print(f'{lang} {label:28} {metric} {100 * errors / total:5.2f}%  median {median:5.0f} ms  p90 {p90:5.0f} ms  RTF {rtf:.3f}')


# The shortest clips, where Cohere's automatic language detection is documented to be weakest.
SHORT = 25
for lang, tsv in LANGS.items():
    rows = [line.split('\t') for line in open(tsv).read().split('\n') if line]
    seconds = [int(r[5]) / 16000 for r in rows]
    shortest = sorted(range(len(rows)), key=lambda i: seconds[i])[:SHORT]
    refs = [normalize(rows[i][2]) for i in shortest]
    span = f'{seconds[shortest[0]]:.1f}-{seconds[shortest[-1]]:.1f} s'
    for label, prefix in SYSTEMS:
        hyps = open(f'{prefix}.{lang}.txt').read().split('\n')
        hyps = [normalize(hyps[i]) for i in shortest]
        errors = sum(edits(units(h, lang), units(r, lang)) for h, r in zip(hyps, refs))
        total = sum(len(units(r, lang)) for r in refs)
        metric = 'CER' if lang == 'ko' else 'WER'
        print(f'{lang} shortest {SHORT} ({span}) {label:28} {metric} {100 * errors / total:5.2f}%')
