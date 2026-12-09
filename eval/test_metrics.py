#!/usr/bin/env python3
"""Checks eval/metrics.py on synthetic signals with known answers.
Run: python3 -I eval/test_metrics.py"""
import os
import sys
import tempfile

import numpy as np
from scipy.io import wavfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import metrics  # noqa: E402

RATE = 22050


def voice(f0_start, f0_end, seconds, noise=0.0, seed=0):
    """A glottal-ish pulse train (ten harmonics) gliding in log frequency."""
    t = np.arange(int(seconds * RATE)) / RATE
    f0 = f0_start * (f0_end / f0_start) ** (t / seconds)
    phase = 2 * np.pi * np.cumsum(f0) / RATE
    x = sum(np.sin(k * phase) / k for k in range(1, 11))
    return x + noise * np.random.default_rng(seed).standard_normal(len(x))


def score(x):
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "x.wav")
        wavfile.write(p, RATE, (x / np.max(np.abs(x))).astype(np.float32))
        return metrics.utterance(p)


def test_pitch_follows_glide():
    # Glides fit the 300 ms tail window. 200 -> 280 Hz is 5.8 st; the
    # end is a 50 ms median, so it reads a little under the full glide.
    s = score(np.concatenate([voice(200, 200, 0.6), voice(200, 280, 0.3)]))
    assert 4.5 <= s["rise_st"] <= 6.0, s
    s = score(np.concatenate([voice(200, 200, 0.6), voice(200, 140, 0.3)]))
    assert -6.5 <= s["fall_st"] <= -5.0, s   # 200 -> 140 Hz is -6.2 st


def test_noise_lowers_harmonicity():
    clean = score(voice(180, 180, 1.0))["hnr"]
    noisy = score(voice(180, 180, 1.0, noise=0.3))["hnr"]
    assert clean > noisy + 3, (clean, noisy)


def test_counts_a_pause():
    gap = np.zeros(int(0.3 * RATE))
    s = score(np.concatenate([voice(180, 180, 0.5), gap, voice(180, 180, 0.5)]))
    assert abs(s["pause_ms"] - 300) <= 30, s
    s = score(np.concatenate([voice(180, 180, 0.5), np.zeros(int(0.08 * RATE)), voice(180, 180, 0.5)]))
    assert s.get("pause_ms") is None, s   # 80 ms is a closure, not a pause


def hiss(seconds, seed=1):
    """A final fricative: white noise at speech level."""
    return 0.5 * np.random.default_rng(seed).standard_normal(int(seconds * RATE))


def test_final_fricative_is_not_a_rise():
    # A falling ending, then 60 and 150 ms of hiss: noise can momentarily
    # correlate at a short lag and read as a high pitch.
    for length in (0.06, 0.15):
        for seed in range(5):
            x = np.concatenate([voice(200, 200, 0.6), voice(200, 150, 0.3), hiss(length, seed)])
            s = score(x)
            assert s["fall_st"] <= -2 and s["rise_st"] < 2, (length, seed, s)


def test_shortest_period_wins():
    # A steady 395 Hz voice is 395 Hz, not a multiple of its period.
    s = score(voice(395, 395, 0.5))
    rate, x = 0, None
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "x.wav")
        y = voice(395, 395, 0.5)
        wavfile.write(p, RATE, (y / np.max(np.abs(y))).astype(np.float32))
        rate, x = metrics.load(p)
    f0, _, _, voiced = metrics.pitch_track(x, rate)
    assert abs(12 * np.log2(np.nanmedian(f0[voiced]) / 395)) < 0.5, np.nanmedian(f0[voiced])


def test_rise_measured_from_the_dip():
    # A yes/no ending that dips then rises: 200 -> 170 -> 210 Hz. The rise
    # is from the low point (3.7 st, read as about 2.3 through the analysis
    # windows), not from where the window starts (about 0.2).
    x = np.concatenate([voice(200, 200, 0.6), voice(200, 170, 0.15), voice(170, 210, 0.15)])
    s = score(x)
    assert s["rise_st"] >= metrics.RISE_SEMITONES, s   # reads ~2.3: 40 ms windows blur the dip


def test_dectalk_statements_fall():
    """Real-audio oracle: DECtalk Paul ends statements with a clear fall.
    Its final fricatives read as 300-400 Hz pitch without the octave gate
    (measured: rise 26 st, fall 0). Needs the renders from
    eval/scorecard.sh; skipped when they are absent."""
    d = "build/big/dectalk-paul"
    if not os.path.isdir(d):
        print("skip", "test_dectalk_statements_fall")
        return
    s = metrics.summary(metrics.folder(d))
    assert s["fall_st"] <= -3 and s["rise_st"] < 1, s


if __name__ == "__main__":
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            try:
                fn(); print("ok  ", name)
            except AssertionError as e:
                failed += 1; print("FAIL", name, e)
    sys.exit(1 if failed else 0)
