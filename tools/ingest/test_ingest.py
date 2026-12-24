"""Run python3 -m unittest discover -s tools/ingest."""

import tempfile
import unittest
from pathlib import Path

import numpy as np
from scipy.io import wavfile

from acoustics import SR, inspect, prosody
from pipeline import alignments, edits, item, stage, trace, transcript
from report import report, summary


class Ingestion(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.corpus = self.root / "raw"
        (self.corpus / "wavs").mkdir(parents=True)
        self.path = self.corpus / "wavs/a.wav"

    def test_edits(self):
        self.assertEqual(edits("Two for Sara!", "2 for Sarah."), [])
        self.assertEqual(
            edits("the little blue boat", "the little boat"), [(2, "blue", "-")]
        )
        self.assertEqual(edits("pied terre", "pied de terre"), [(1, "+", "de")])

    def test_corruption_blocks_build(self):
        (self.corpus / "metadata.csv").write_text("a|Text|Text\nb|Word|Word\n")
        self.path.write_bytes(b"bad header")
        records = stage(self.root, self.corpus, set())
        self.assertEqual(report(self.root, records, []), "HOLD")
        self.assertEqual(self.path.read_bytes(), b"bad header")
        self.assertFalse((self.root / "input/metadata.csv").read_text())

    def test_reject_unsafe_ids(self):
        (self.corpus / "metadata.csv").write_text("../a|Text|Text\n")
        with self.assertRaises(ValueError):
            stage(self.root, self.corpus, set())

    def test_weak_vowel_requires_independent_evidence(self):
        wavfile.write(self.path, SR, np.zeros(SR, dtype=np.int16))
        path = self.root / "a.tsv"
        path.write_text("a\t1\tbank\tAH0\t94\t95\t96\t99\n")
        for hypothesis, hold in [("the bank", False), ("the old bank", True)]:
            r = item("a", self.path, "the bank", "source")
            r.update(seconds=1.0, speech_db=-20, quarantined=False)
            transcript(r, hypothesis)
            alignments(path, {"a": r}, True)
            self.assertEqual(r["quarantined"], hold)

    def test_wrong_trace_fails_closed(self):
        path = self.root / "x.tsv"
        path.write_text(
            "leftIndex\tutterance\tposition\tleft\tright\tcontinued\tleftWord\n"
            "0\t0\t0\tT\tAA\tfalse\ttalk\n"
        )
        with self.assertRaises(ValueError):
            trace(path, [("abc", [("S",), ("AA",)])])

    def test_clips_and_dropout(self):
        x = np.full(SR, 0.025, dtype="f")
        x[5000:5300] = 0
        x[8000:8050] = 1
        flags = {}
        inspect(x, lambda code, t, _, priority: flags.update({code: priority}))
        self.assertEqual(flags["clipping"], 100)
        self.assertEqual(flags["dropout"], 100)

    def test_short_word_and_pause(self):
        from unittest.mock import patch

        t = np.arange(0, 1, 0.005)
        issues = []
        phones = [
            ("UW", "blue", 0, 0.049),
            ("sil", "-", 0.049, 0.45),
            ("OW", "boat", 0.45, 0.62),
        ]
        with patch("acoustics.pitch", return_value=(t, np.full_like(t, 180.0))):
            prosody(
                np.zeros(SR), phones, "Blue boat.", lambda code, *_: issues.append(code)
            )
        self.assertIn("duration", issues)
        self.assertIn("pause", issues)

    def test_contextual_pitch_peak(self):
        from unittest.mock import patch

        t = np.arange(0, 1, 0.005)
        for hz, flag in [(205, False), (298, True), (286, True)]:
            f = np.full_like(t, 212.0)
            f[t < 0.20] = 256
            f[(t >= 0.20) & (t < 0.35)] = hz
            f[(t >= 0.35) & (t < 0.50)] = 204
            phones = [
                ("AY", "swipe", 0.05, 0.2),
                ("AY", "right", 0.2, 0.35),
                ("UW", "to", 0.35, 0.50),
            ]
            issues = []
            with patch("acoustics.pitch", return_value=(t, f)):
                prosody(
                    np.zeros(SR),
                    phones,
                    "Swipe right to move.",
                    lambda code, *_: issues.append(code),
                )
            self.assertEqual("pitch" in issues, flag)

    def test_bad_render_blocks(self):
        r = item("x", self.path, "the next one", "fast")
        transcript(r, "")
        self.assertEqual(summary({}, [r])["status"], "HOLD")
