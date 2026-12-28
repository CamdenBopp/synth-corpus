"""Acoustic cross-check for strong sibilant/vowel changes. Requires NumPy."""
import argparse
from collections import defaultdict
from pathlib import Path
import wave

import numpy as np
from score import predictions


def kind(p):
    if p in {'S', 'SH', 'Z', 'ZH'}:
        return 'sib'
    if p[0] in 'AEIOU':
        return 'vowel'
    return ''


def landmarks(path, phones):
    with wave.open(str(path)) as src:
        rate = src.getframerate()
        if (rate, src.getnchannels(), src.getsampwidth()) != (22050, 1, 2):
            raise ValueError(path)
        x = np.frombuffer(src.readframes(src.getnframes()), dtype='<i2')
    # Compare high-frequency noise with energy in the vowel formant region.
    freq = np.fft.rfftfreq(256, 1/rate)
    window = np.hanning(256)
    for i, (left, right) in enumerate(zip(phones, phones[1:])):
        a, b = kind(left[0]), kind(right[0])
        if not a or not b or a == b or min(left[2]-left[1], right[2]-right[1]) < 70:
            continue
        # Center the search halfway between the competing times.
        t = left[2] - 5 + np.arange(-68, 69)
        indices = np.rint(t*rate/1000).astype(int)[:, None] + np.arange(-128, 128)
        if indices.min() < 0 or indices.max() >= len(x):
            continue
        power = np.abs(np.fft.rfft(x[indices]*window))**2
        high = power[:, freq >= 4000].sum(axis=1)
        low = power[:, (freq >= 150) & (freq < 3000)].sum(axis=1)
        ratio = 10*np.log10((high+1)/(low+1))
        change = (ratio[16:]-ratio[:-16]) * (1 if b == 'sib' else -1)
        k = int(change.argmax())
        if change[k] >= 15:
            yield a+'->'+b, i, t[k+8]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('corpus', type=Path)
    parser.add_argument('original')
    parser.add_argument('earlier')
    args = parser.parse_args()
    # Uniform sample outside the training stride and both marked sets.
    folder = Path(__file__).parent
    exclude = {s.split()[0] for name in ('pilot', 'check')
               for s in (folder/(name+'.txt')).read_text().splitlines() if s.startswith('LJ')}
    ids = [line.split('|')[0] for line in (args.corpus/'metadata.csv').read_text().splitlines()]
    ids = [uid for uid in ids[2::24] if uid not in exclude]
    base, new = (predictions(path, ids) for path in (args.original, args.earlier))
    errors = defaultdict(list)
    for uid in ids:
        phones = base[uid][0]
        candidate = new[uid][0]
        if not phones or [p[0] for p in phones] != [p[0] for p in candidate]:
            raise ValueError(uid)
        for label, i, t in landmarks(args.corpus/'wavs'/(uid+'.wav'), phones):
            errors[label].append((phones[i][2]-t, candidate[i][2]-t))
    print(len(ids), 'clips. Columns are original and earlier, in ms.')
    for label, pairs in sorted(errors.items()):
        print(label, len(pairs), 'median signed', np.median(pairs, axis=0),
              'median absolute', np.median(np.abs(pairs), axis=0))


if __name__ == '__main__':
    main()
