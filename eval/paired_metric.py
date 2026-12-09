"""eval/paired_metric.py A B [column]: paired bootstrap of a per-sentence
evaluate metric (default mfcc_distance) between two eval/folds.sh runs,
over all four folds. Prints the mean difference B - A and its 95% interval."""
import random, sys

def load(tag, col):
    out = {}
    for off in (8, 24, 32, 48):
        lines = open(f'build/folds/{tag}-{off}.eval.tsv').read().splitlines()
        head = lines[0].split('\t'); c = head.index(col)
        for l in lines[1:]:
            f = l.split('\t')
            try: out[f[0]] = float(f[c])
            except ValueError: pass
    return out

col = sys.argv[3] if len(sys.argv) > 3 else 'mfcc_distance'
a, b = load(sys.argv[1], col), load(sys.argv[2], col)
keys = sorted(set(a) & set(b))
d = [b[k] - a[k] for k in keys]
rng = random.Random(0)
boots = sorted(sum(rng.choice(d) for _ in d) / len(d) for _ in range(2000))
print(f'{col} {sys.argv[2]} - {sys.argv[1]}: {sum(d)/len(d):+.3f} (A {sum(a[k] for k in keys)/len(keys):.3f}), 95% [{boots[50]:+.3f}, {boots[1949]:+.3f}], n {len(keys)}')
