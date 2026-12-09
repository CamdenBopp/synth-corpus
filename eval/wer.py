#!/usr/bin/env python3
"""wer.py <sentences.txt> <asr output tsv>: word error rate per sentence and overall.
The ASR tsv has 'NNN.wav<TAB>transcript', NNN = 1-based sentence number."""
import re, sys

def words(s):
    s = s.lower().replace("-", " ")
    return re.sub(r"[^a-z0-9' ]", " ", s).split()

def distance(a, b):
    d = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        prev, d[0] = d[0], i
        for j in range(1, len(b) + 1):
            cur = min(d[j] + 1, d[j - 1] + 1, prev + (a[i - 1] != b[j - 1]))
            prev, d[j] = d[j], cur
    return d[len(b)]

NUMBERS = {"7:15": "seven fifteen", "100": "one hundred", "3": "three", "2": "two"}
refs = [l.strip() for l in open(sys.argv[1]) if l.strip()]
errors = total = 0
for line in open(sys.argv[2]):
    if "\t" not in line: continue
    name, hyp = line.rstrip("\n").split("\t", 1)
    n = int(re.match(r"(\d+)", name).group(1))
    for k, v in NUMBERS.items(): hyp = hyp.replace(k, v)
    hyp = hyp.replace("°C", " degrees celsius").replace("°", " degrees")
    r, h = words(refs[n - 1]), words(hyp)
    e = distance(r, h); errors += e; total += len(r)
    print(f"{n:3d} {100*e/len(r):5.1f}%  {hyp}")
print(f"WER {100*errors/total:.1f}% ({errors}/{total} words)")
