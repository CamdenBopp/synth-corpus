"""eval/paired.py A B: paired bootstrap of recognition errors between two
eval/folds.sh runs (tags A and B), resampling sentences across all four
folds. Prints the total difference B - A and its 95% interval."""
import random, re, sys

def errors(ref, hyp):
    # word-level edit distance
    d = list(range(len(hyp) + 1))
    for i, r in enumerate(ref, 1):
        prev, d[0] = d[0], i
        for j, h in enumerate(hyp, 1):
            prev, d[j] = d[j], min(d[j] + 1, d[j - 1] + 1, prev + (r != h))
    return d[len(hyp)]

def per_sentence(tag):
    out = {}
    for off in (8, 24, 32, 48):
        refs = [l.split() for l in open(f'build/folds/{tag}-{off}/refs.norm.txt')]
        hyp = {}
        for l in open(f'build/folds/{tag}-{off}.tsv'):
            f, t = l.rstrip('\n').split('\t', 1)
            hyp[int(re.sub(r'\D', '', f.split('/')[-1]))] = t.split()
        for i, r in enumerate(refs, 1):
            out[(off, i)] = errors(r, hyp.get(i, []))
    return out

a, b = per_sentence(sys.argv[1]), per_sentence(sys.argv[2])
keys = sorted(set(a) & set(b))
diffs = [b[k] - a[k] for k in keys]
rng = random.Random(0)
boots = sorted(sum(rng.choice(diffs) for _ in diffs) for _ in range(2000))
print(f'{sys.argv[2]} - {sys.argv[1]}: {sum(diffs):+d} over {len(keys)} sentences, 95% [{boots[50]:+d}, {boots[1949]:+d}]')
