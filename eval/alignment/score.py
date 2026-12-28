"""Local FA-Bench-inspired landmark check on voicebuild align output."""
import argparse
from collections import defaultdict
from dataclasses import dataclass, field
from statistics import mean


def references(path):
    result = {}
    with open(path) as src:
        for line in src:
            if not line.strip() or line.startswith('#'):
                continue
            uid, *tokens, end = line.split()
            phones, words = [], []
            for token in tokens:
                word, entries = token.split('=')
                first = len(phones)
                for entry in entries.split(','):
                    label, ms = entry.split(':')
                    phones.append((label, int(ms)))
                if word != '-':
                    words.append((word, first, len(phones)))
            times = [p[1] for p in phones] + [int(end.split(':')[1])]
            if uid in result or any(a >= b for a, b in zip(times, times[1:])):
                raise ValueError(uid)
            result[uid] = ([(p, t, times[i+1]) for i, (p, t) in enumerate(phones)],
                           [(w, times[a], times[b]) for w, a, b in words])
    return result


def ms(frame):
    # VoiceBuilder's integer half-window convention.
    return max(0, int(frame)*221 - 110) * 1000 / 22050


def predictions(path, ids):
    result = {uid: ([], []) for uid in ids}
    last = {}
    with open(path) as src:
        if 'hop 221 samples at 22050 Hz' not in next(src):
            raise ValueError('unexpected alignment format')
        for line in src:
            uid, rest = line.split('\t', 1)
            if uid not in result:
                continue
            index, word, phone, start, _, _, end = rest.split('\t')
            phones, words = result[uid]
            a, b = ms(start), ms(end)
            if phones and phones[-1][2] != a:
                raise ValueError('discontinuous alignment: ' + uid)
            phones.append((phone.rstrip('012'), a, b))
            if index != '-':
                if last.get(uid) == index:
                    a = words.pop()[1]
                words.append((word.lower(), a, b))
            last[uid] = index
    for phones, _ in result.values():
        while phones and phones[0][0] == 'sil':
            phones.pop(0)
        while phones and phones[-1][0] == 'sil':
            phones.pop()
    return result


def matches(ref, hyp):
    """Minimum edit alignment by label only. Prefer diagonal on ties."""
    d = [list(range(len(hyp)+1))]
    for i, r in enumerate(ref, 1):
        row = [i]
        for j, h in enumerate(hyp, 1):
            row.append(min(row[-1]+1, d[-1][j]+1, d[-1][j-1]+(r[0] != h[0])))
        d.append(row)
    i, j = len(ref), len(hyp)
    pairs = {}
    while i and j:
        same = ref[i-1][0] == hyp[j-1][0]
        if d[i][j] == d[i-1][j-1] + (not same):
            i, j = i-1, j-1
            if same:
                pairs[i] = j
        elif d[i][j] == d[i-1][j]+1:
            i -= 1
        else:
            j -= 1
    return pairs


def boundaries(phones):
    if not phones:
        return
    yield 'pause/edge', phones[0][1]
    for left, right in zip(phones, phones[1:]):
        p = right[0]
        if 'sil' in (left[0], p):
            kind = 'pause/edge'
        elif p in ('P', 'T', 'K', 'B', 'D', 'G'):
            kind = 'stop'
        elif p[0] in 'AEIOU':
            kind = 'vowel'
        else:
            kind = 'other_C'
        yield kind, right[1]
    yield 'pause/edge', phones[-1][2]


@dataclass
class Stats:
    ref: int = 0
    hyp: int = 0
    errors: list = field(default_factory=list)

    def report(self, tag, name):
        hits = sum(abs(x) <= 20 for x in self.errors)
        f1 = 200*hits/(self.ref+self.hyp) if self.ref+self.hyp else float('nan')
        mae = mean(map(abs, self.errors)) if self.errors else float('nan')
        bias = mean(self.errors) if self.errors else float('nan')
        print(tag, name, self.ref, self.hyp, len(self.errors), hits,
              f'{f1:.2f}', f'{mae:.2f}', f'{bias:.2f}', sep='\t')


def score(reference, prediction, stats):
    rp, rw = reference
    hp, hw = prediction
    for name in ('word', 'start', 'end'):
        n = 2 if name == 'word' else 1
        stats[name].ref += n*len(rw)
        stats[name].hyp += n*len(hw)
    for i, j in matches(rw, hw).items():
        for k, name in enumerate(('start', 'end'), 1):
            error = hw[j][k] - rw[i][k]
            stats[name].errors.append(error)
            stats['word'].errors.append(error)
    pairs = matches(rp, hp)
    pairs.update({-1: -1, len(rp): len(hp)})
    pred = list(boundaries(hp))
    for kind, _ in pred:
        stats[kind].hyp += 1
        stats['phone'].hyp += 1
    for i, (kind, t) in enumerate(boundaries(rp)):
        for name in (kind, 'phone'):
            stats[name].ref += 1
            if i in pairs and pairs.get(i-1) == pairs[i]-1:
                stats[name].errors.append(pred[pairs[i]][1] - t)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('marks')
    parser.add_argument('tsv')
    parser.add_argument('--clips', action='store_true')
    args = parser.parse_args()
    refs = references(args.marks)
    preds = predictions(args.tsv, refs)
    print('clip tier ref hyp matched hits F1_pct MAE_ms bias_ms'.replace(' ', '\t'))
    total = defaultdict(Stats)
    for uid, ref in refs.items():
        score(ref, preds[uid], total)
        if args.clips:
            local = defaultdict(Stats)
            score(ref, preds[uid], local)
            for name in ('word', 'phone'):
                local[name].report(uid, name)
    for name, stat in total.items():
        stat.report('ALL', name)
