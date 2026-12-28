"""Build selection.bin for a v2 Swift voice. The synthesizer needs no Python."""
import argparse
from pathlib import Path
import struct
import numpy as np

# File order of SynthText.Phone
PHONES = "AA AE AH AO AW AY B CH D DH EH ER EY F G HH IH IY JH K L M N NG OW OY P R S SH T TH UH UW V W Y Z ZH sil".split()


def pronunciation(path, ids, units, phones):
    """Attach low-tail pronunciation penalties only to verified alignments."""
    index = {s: i for i, s in enumerate(Path(ids).read_text().splitlines())}
    first = np.searchsorted(units[:, 21], np.arange(len(index) + 1))
    if len(index) != units[-1, 21] + 1:
        raise ValueError("ID list does not match the voice")
    scores = np.full((len(units), 2), np.nan, dtype=np.float32)
    with Path(path).open() as src:
        next(src)
        for line in src:
            key, pos, phone, _, value = line.strip().split('\t')
            n = index[key]
            i = int(first[n]) + int(pos)
            if i < first[n] or i > first[n+1]:
                raise ValueError(f"unexpected position in {key}")
            for j, side in [(i, 0), (i-1, 1)]:
                if first[n] <= j < first[n+1]:
                    if PHONES[phones[j, side]] != phone:
                        raise ValueError(f"phone sequence differs in {key} at {pos}")
                    scores[j, side] = float(value)
    valid = np.isfinite(scores) & (phones != 39)
    coverage = valid.sum() / max(1, (phones != 39).sum())
    if coverage < .95:
        raise ValueError(f"only {coverage:.2%} of speech halves have scores")
    print(f"pronunciation coverage {coverage:.3%}")
    penalty = np.zeros_like(scores)
    for p in range(39):
        mask = (phones == p) & valid
        if mask.sum() < 100:
            continue
        low, knee = np.percentile(scores[mask], [1, 12])
        penalty[mask] = np.clip((knee - scores[mask]) / max(.1, knee-low), 0, 2)
    return penalty


def edge(x, cut, boundary, direction):
    # 10 ms of retained signal at a cut. Clamp to the phone half.
    length = np.abs(boundary-cut).clip(1, 220)
    offsets = np.arange(220)
    a = cut[:, None] + direction * np.minimum(offsets, length[:, None]-1)
    if direction < 0:
        a -= 1
    y = x[a.clip(0, len(x)-1)].astype('f') / 32768
    def level(z):
        return 10*np.log10(1e-9 + np.mean(z*z, axis=1))
    power = level(y)
    high = level(np.diff(y, axis=1))
    slope = (level(y[:, 110:]) - level(y[:, :110])) * direction
    # Quarter dB precision for tilt and slopes, half dB for energy.
    return np.rint(np.stack([2*power+180, 4*(high-power)+160, 4*slope+128], 1)).clip(0, 255).astype('u1')


def acoustics(x, u, phones):
    n = len(u)
    features = np.empty((n, 2, 3), dtype='u1')
    burst = np.full((n, 2), -100., dtype='f')
    for i in range(0, n, 4096):
        s = slice(i, i+4096)
        start, end, middle = u[s, 2:5].T.astype('i8')
        for side, (cut, direction) in enumerate([(start, 1), (end, -1)]):
            features[s, side] = edge(x, cut, middle, direction)
            # Loudest 5 ms burst in the retained half of a release or fricative.
            rows = np.flatnonzero(np.isin(phones[s, side], [8, 19, 26, 28, 29, 30, 37]))
            if not len(rows):
                continue
            lo = np.minimum(cut, middle)[rows]
            hi = np.maximum(cut, middle)[rows]
            centers = (lo[:, None] + (hi-lo)[:, None] * np.linspace(0, 1, 21)).astype(int)
            loc = (centers[:, :, None] + np.arange(-55, 56)).clip(lo[:, None, None], hi[:, None, None]-1)
            y = x[loc].astype('f') / 32768
            power = np.mean(np.diff(y, axis=2)**2, axis=2)
            burst[i+rows, side] = 10*np.log10(1e-9 + power.max(axis=1))
    level = features[:, :, 0].astype('f') / 2 - 90
    begins = np.r_[0, np.flatnonzero(np.diff(u[:, 21])) + 1]
    ends = np.r_[begins[1:], n]
    speech = np.repeat([np.percentile(level[a:b], 80) for a,b in zip(begins,ends)], ends-begins)
    bright = np.clip((burst - speech[:, None] - 5) / 5, 0, 2)
    return features, bright


def train(edges, units, phones):
    """Logistic discrimination of intact versus shuffled same-phone cuts.
    Split by recording before shuffling. Reversed levels are equally costly.
    """
    ix = np.flatnonzero((units[:-1, 21] == units[1:, 21]) &
                        (units[:-1, 22]+1 == units[1:, 22]) & (phones[:-1, 1] != 39))
    def examples(test):
        rng = np.random.default_rng(19)
        rows = []
        for p in range(39):
            a = ix[(phones[ix, 1] == p) & ((units[ix, 21] % 10 == 0) == test)]
            if len(a) < 10:
                continue
            b = rng.permutation(a)
            ok = units[a, 21] != units[b, 21]
            a, b = a[ok], b[ok]
            for label, right in enumerate([a, b]):
                delta = edges[a, 1].astype(float) - edges[right+1, 0]
                delta[:, 2] = edges[a, 1, 2].astype(float) + edges[right+1, 0, 2].astype(float) - 256
                rows.append(np.column_stack([np.abs(delta).clip(0, 64), np.ones(len(a)), np.full(len(a), label)]))
        if not rows:
            raise ValueError("insufficient examples of speech joins")
        data = np.concatenate(rows)
        return data[:, :4], data[:, 4]
    x, y = examples(False)
    beta = np.zeros(4)
    for _ in range(10):
        prob = 1/(1+np.exp(-np.clip(x @ beta, -30, 30)))
        h = x.T @ (x * (prob*(1-prob))[:, None]) + np.eye(4)
        beta -= np.linalg.solve(h, x.T @ (prob-y) + beta)
    test, target = examples(True)
    print('join pairs', len(x), 'held out', len(test), 'accuracy', round(float(((test @ beta > 0) == target).mean()), 4), 'weights', beta)
    return beta


def build(voice, ids, gop):
    src = voice / 'units.bin'
    with src.open('rb') as f:
        magic, version, rate, n = struct.unpack('<IIdQ', f.read(24))
    if (magic, version, rate) != (0x53594e56, 2, 22050) or src.stat().st_size != n*92+24 or not n:
        raise ValueError('expected a 22050 Hz v2 voice')
    units = np.memmap(src, dtype='<u4', mode='r', offset=24).reshape(n, 23)
    phones = units.view('u1')[:, :2]
    x = np.memmap(voice/'pool.pcm', dtype='<i2', mode='r')
    if np.any(units[:, 3] > len(x)) or np.any(units[:, 2] >= units[:, 3]):
        raise ValueError('invalid pool offsets')
    poor = pronunciation(gop, ids, units, phones)
    edges, bright = acoustics(x, units, phones)
    model = train(edges, units, phones)
    f0 = units.view('<f4')[:, [12, 20]]
    jumps = np.abs(np.log2(np.maximum(1, f0[:, 0])/np.maximum(1, f0[:, 1])))
    unstable = np.where(f0.min(axis=1)>0, np.clip((12*jumps-4)/5, 0, 1), 0)
    cost = .65*poor.sum(axis=1) + 1.6*bright.max(axis=1) + .7*unstable
    rows = np.zeros((n, 8), dtype='u1')
    rows[:, :6] = edges.reshape(n, 6)
    rows[:, 6] = np.rint(cost*32).clip(0,255)
    # Unit order check shared with the Swift reader.
    signature = int((units[:, 2].astype('u8') * np.arange(1, n+1, dtype='u8')).sum(dtype='u8'))
    path = voice/'selection.bin'
    with path.with_suffix('.tmp').open('wb') as out:
        out.write(struct.pack('<4sIQQ4f', b'SQC1', n, len(x), signature, *model))
        rows.tofile(out)
    path.with_suffix('.tmp').replace(path)
    print(n, 'units;', np.count_nonzero(rows[:, 6]), 'nonzero penalties')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('voice', type=Path)
    parser.add_argument('ids', type=Path, help='utterance IDs in database order')
    parser.add_argument('gop', type=Path, help='voicebuild gop --real .phones output')
    build(**vars(parser.parse_args()))
