import tempfile
import unittest
from collections import defaultdict
from contextlib import redirect_stdout
from io import StringIO

from earlier import adjust
from score import Stats, predictions, references, score


class TimingTests(unittest.TestCase):
    def setUp(self):
        self.stats = defaultdict(Stats)
        self.phones = [('K', 0, 60), ('AE', 60, 140), ('T', 140, 180)]
        self.words = [('cat', 0, 180)]

    def compare(self, phones, words):
        score((self.phones, self.words), (phones, words), self.stats)

    def test_tolerance(self):
        self.compare(self.phones, [('cat', 20, 201)])
        out = StringIO()
        with redirect_stdout(out):
            self.stats['word'].report('x', 'word')
        self.assertEqual(out.getvalue().split()[2:], ['2','2','2','1','50.00','20.50','20.50'])

    def test_missing_utterance(self):
        self.compare([], [])
        self.assertEqual(self.stats['phone'], Stats(4, 0))
        self.assertEqual(self.stats['word'], Stats(2, 0))

    def test_relabel(self):
        self.compare([self.phones[0], ('AH', 60, 140), self.phones[2]], [('cut', 0, 180)])
        self.assertEqual(self.stats['phone'], Stats(4, 4, [0, 0]))
        self.assertEqual(self.stats['word'], Stats(2, 2))

    def test_inserted_silence(self):
        self.compare([('K', 0, 45), ('sil', 45, 60)] + self.phones[1:], self.words)
        self.assertEqual(self.stats['phone'], Stats(4, 5, [0, 0, 0]))
        self.assertEqual(self.stats['pause/edge'], Stats(2, 4, [0, 0]))
        self.assertEqual(self.stats['stop'], Stats(1, 1, [0]))

    def test_parse(self):
        with tempfile.NamedTemporaryFile(mode='w') as f:
            f.write('x a=AH:25 -=sil:55 a=AH:85 -:115\n')
            f.flush()
            ref = references(f.name)
        with tempfile.NamedTemporaryFile(mode='w') as f:
            f.write('# hop 221 samples at 22050 Hz\n')
            for i, label in enumerate(['- - sil', '0 a AH0', '- - sil', '1 a AH1', '- - sil']):
                print('x', *label.split(), *range(i*3, i*3+4), sep='\t', file=f)
            f.flush()
            hyp = predictions(f.name, ref)
        score(ref['x'], hyp['x'], self.stats)
        self.assertEqual(len(self.stats['phone'].errors), 4)
        self.assertEqual(len(self.stats['word'].errors), 4)
        self.assertLess(max(map(abs, self.stats['word'].errors)), 0.4)

    def test_constrained_shift(self):
        def row(*frames):
            return ['id', '0', 'cat', 'K'] + list(map(str, frames))
        rows = [row(0,1,2,3), row(3,4,7,9), row(9,10,11,12)]
        self.assertEqual(list(adjust(rows)), [rows[0], row(3,4,6,8), row(8,9,10,12)])
        with self.assertRaises(ValueError):
            list(adjust([rows[0], rows[2]]))


class VowelTests(unittest.TestCase):
    def test_v2_only_changes_eligible_boundaries(self):
        from vowels import modify, HEADER, RECORD_SIZE, SAMPLES
        records = [(6,0,450), (0,6,450), (39,0,450), (6,0,441), (0,1,450)]
        table = bytearray(HEADER.pack(0x53594E56, 2, 22050, len(records)))
        for left, right, boundary in records:
            record = bytearray(RECORD_SIZE)
            record[:2] = bytes([left, right])
            SAMPLES.pack_into(record, 8, 0, 900, boundary)
            table.extend(record)
        expected = table.copy()
        SAMPLES.pack_into(expected, HEADER.size+8, 0, 900, 229)
        self.assertEqual(modify(table), 1)
        self.assertEqual(table, expected)
        with self.assertRaises(ValueError):
            modify(table[:-1])
