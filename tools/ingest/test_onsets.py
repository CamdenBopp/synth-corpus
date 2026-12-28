"""Acoustic regressions for spliced sibilants and long initial liquids."""

import tempfile
import unittest
from pathlib import Path

import numpy as np

from acoustics import SR, onsets
from pipeline import flagger, item, render_trace, transcript
from report import summary


class OnsetTests(unittest.TestCase):
    def fricative(
        self,
        following="T",
        donor="OW",
        pulse=0.08,
        joined=True,
        offset=0,
        same_word=False,
        name="street",
        phone="S",
    ):
        # A steady hiss, optionally followed by a 10 ms lower-frequency pulse.
        x = np.zeros(SR)
        t = np.arange(2205) / SR
        x[2205:4410] = 0.02 * np.sin(2 * np.pi * 5600 * t)
        x[4190:4410] += pulse * np.sin(2 * np.pi * 200 * t[:220])
        phones = [
            ("N", "1" if same_word else "0", 0, 0.1),
            (phone, "1", 0.1, 0.2),
            (following, "1", 0.2, 0.3),
            ("sil", "-", 0.3, 1),
        ]
        links = [
            {"following": donor, "next_word": "so"},
            {"target": name, "joined": joined},
            {"target": name, "joined": False},
        ]
        r = item("1", Path("sample.wav"), name, "normal")
        transcript(r, name)
        onsets(x, phones, links, [0.2 + offset] if joined else [], flagger(r))
        return r

    def test_extra_vowel_holds_even_with_correct_transcript(self):
        r = self.fricative()
        self.assertEqual(r["issues"][0]["code"], "vowel_leak")
        self.assertAlmostEqual(r["issues"][0]["time"], 0.195)
        self.assertEqual(summary({}, [r])["status"], "HOLD")

    def test_mismatched_vowel_with_pulse_needs_review(self):
        for phone in ("S", "SH"):
            r = self.fricative(following="AA", name="shop", phone=phone)
            self.assertEqual(r["issues"][0]["code"], "onset_join")
            self.assertEqual(summary({}, [r])["status"], "REVIEW")

    def test_clean_hiss_and_safe_transitions(self):
        for params in [
            dict(pulse=0),
            dict(joined=False),
            dict(offset=-0.05),
            dict(donor="T"),
            dict(donor="AA", following="AA"),
            dict(donor=None),
            dict(same_word=True),
        ]:
            with self.subTest(**params):
                self.assertFalse(self.fricative(**params)["issues"])

    def test_long_liquid_relative_to_neighbors(self):
        for duration, vowel, expected in [
            (0.15, 0.15, True),
            (0.096, 0.14, False),
            (0.15, 0.25, False),
        ]:
            b = 0.06 + duration
            phones = [
                ("AH", "0", 0, 0.06),
                ("L", "1", 0.06, b),
                ("EY", "1", b, b + vowel),
                ("K", "1", b + vowel, 0.5),
            ]
            issues = []
            onsets(
                np.zeros(SR),
                phones,
                [{}, {"target": "late", "joined": False}, {"joined": False}],
                [],
                lambda code, *_: issues.append(code),
            )
            self.assertEqual(issues, ["long_onset"] if expected else [])

    def test_trace_keeps_the_recorded_vowel_and_requires_the_correct_join(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "001.wav"
            f.with_suffix(".units.tsv").write_text(
                "leftIndex\tutterance\tposition\tleft\tright\tcontinued\tleftWord\n"
                "0\t0\t0\tN\tS\tfalse\teven\n"
                "1\t1\t0\tS\tT\tfalse\tstrokes\n"
            )
            f.with_suffix(".phones.tsv").write_text(
                "N 0 0 0.1\nS 1 0.1 0.2\nT 1 0.2 0.3\n"
            )
            f.with_suffix(".joins.txt").write_text("0.2\n")
            groups = [
                (
                    "a",
                    [
                        ("N", "even", 0, 0.1, "0"),
                        ("S", "so", 0.1, 0.2, "1"),
                        ("OW", "so", 0.2, 0.3, "1"),
                    ],
                ),
                ("b", [("S", "strokes", 0, 0.1, "0"), ("T", "strokes", 0.1, 0.2, "0")]),
            ]
            phones, links, joins = render_trace(f, groups)
            self.assertEqual(links[0]["following"], "OW")
            self.assertIsNone(links[1]["following"])
            self.assertEqual(joins, [0.2])
            with self.assertRaises(ValueError):
                onsets(np.zeros(SR), phones, links, [], self.fail)

    def test_default_probes_include_the_three_story_contexts(self):
        prompts = Path(__file__).with_name("probes.txt").read_text().splitlines()
        for phrase in (
            "halfway across the lake",
            "the soft knock of the oars",
            "Three slow, even strokes",
        ):
            self.assertTrue(any(phrase in line for line in prompts))
