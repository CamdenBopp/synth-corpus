"""Experimental one-hop timing correction. Reads Swift alignments, writes a new TSV."""
import sys
from itertools import groupby


def adjust(rows):
    # Shift all internal state edges together. Keep endpoints fixed and
    # leave a frame per state even when the first phone is already minimal.
    previous = 0
    for i, row in enumerate(rows):
        a, b, c, d = map(int, row[4:])
        if not (a < b < c < d) or (i == 0 and a != 0) or (i and a != int(rows[i - 1][7])):
            raise ValueError(f"invalid state sequence: {row}")
        first = max(previous + 1, b - 1)
        second = max(first + 1, c - 1)
        end = d if i == len(rows) - 1 else max(second + 1, d - 1)
        yield row[:4] + list(map(str, [previous, first, second, end]))
        previous = end


if __name__ == '__main__':
    with open(sys.argv[1]) as src, open(sys.argv[2], 'x') as dst:
        header = next(src)
        if not header.startswith('#') or 'hop 221 samples at 22050 Hz' not in header:
            raise ValueError('expected voicebuild align output at 22050 Hz')
        dst.write(header)
        fields = (line.rstrip('\n').split('\t') for line in src)
        for _, group in groupby(fields, key=lambda r: r[0]):
            for row in adjust(list(group)):
                print(*row, sep='\t', file=dst)
