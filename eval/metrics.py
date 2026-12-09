#!/usr/bin/env python3
"""Signal metrics for a folder of rendered utterances, scored against the
real recordings of the same sentences where a reference folder is given.

    metrics.py DIR [--ref REALDIR] [--questions QDIR]

Prints one "name value" line per metric. Everything is rule-based: frame
autocorrelation gives F0 and harmonicity (Boersma 1993), log-mel frames give
spectral flux, frame energy gives pauses.
"""
import argparse
import glob
import os
import sys

import warnings

import numpy as np
from scipy.io import wavfile

warnings.filterwarnings("ignore", category=wavfile.WavFileWarning)

FRAME_HOP = 0.010          # seconds between analysis frames
WINDOW = 0.040             # analysis window: two periods of 50 Hz
F0_MIN, F0_MAX = 70.0, 400.0
VOICING_THRESHOLD = 0.45   # normalized autocorrelation peak for "voiced"
SILENCE_DB = -40.0         # frame energy below the utterance peak = silence
MIN_PAUSE = 0.150          # shorter gaps are closures, not pauses
EDGE_TRIM = 0.100          # ignore leading/trailing silence padding
TAIL_SECONDS = 0.300       # last voiced stretch used for final rise/fall
RISE_SEMITONES = 2.0       # a tail that climbs this much counts as a rise
MEL_BANDS = 40
OCTAVE = 12.0              # semitones above the median: noise, not pitch
SUBHARMONIC_TOLERANCE = 0.03  # peak height a shorter lag may give up
END_FRAMES = 5             # the utterance's final pitch: median of these       # beyond this from the local median = not pitch


def load(path):
    rate, x = wavfile.read(path)
    x = x.astype(np.float64)
    if x.ndim > 1:
        x = x.mean(axis=1)
    peak = np.max(np.abs(x))
    return rate, (x / peak if peak > 0 else x)


def frames(x, rate):
    n, hop = int(WINDOW * rate), int(FRAME_HOP * rate)
    count = max(0, 1 + (len(x) - n) // hop)
    idx = np.arange(n)[None, :] + hop * np.arange(count)[:, None]
    return x[idx] * np.hanning(n)[None, :]


def pitch_track(x, rate):
    """Per frame (f0 or nan, harmonicity r in [0, 1], energy dB)."""
    f = frames(x, rate)
    energy = 10 * np.log10(np.sum(f * f, axis=1) + 1e-12)
    n = f.shape[1]
    spec = np.fft.rfft(f, 2 * n)
    ac = np.fft.irfft(np.abs(spec) ** 2)[:, :n]
    # Divide out the window's own autocorrelation (Boersma 1993).
    w = np.hanning(n)
    wac = np.fft.irfft(np.abs(np.fft.rfft(w, 2 * n)) ** 2)[:n]
    norm = ac / np.maximum(ac[:, :1], 1e-12) / np.maximum(wac / wac[0], 1e-3)
    lo, hi = int(rate / F0_MAX), min(n - 1, int(rate / F0_MIN))
    # Every multiple of the period is an equally good peak for a steady
    # voice, so take the shortest lag whose local peak comes within
    # SUBHARMONIC_TOLERANCE of the best (Boersma's octave cost, simplified).
    band = norm[:, lo:hi]
    best = band.max(axis=1, keepdims=True)
    peak = np.zeros_like(band, dtype=bool)
    peak[:, 1:-1] = (band[:, 1:-1] >= band[:, :-2]) & (band[:, 1:-1] >= band[:, 2:])
    good = peak & (band >= best - SUBHARMONIC_TOLERANCE)
    first = np.where(good.any(axis=1), np.argmax(good, axis=1), np.argmax(band, axis=1))
    lags = first + lo
    r = np.clip(norm[np.arange(len(lags)), lags], 0, 0.999)
    loud = energy > energy.max() + SILENCE_DB
    voiced = (r > VOICING_THRESHOLD) & loud
    f0 = np.where(voiced, rate / lags, np.nan)
    keep = voiced.copy()
    # Final fricatives and breath can correlate at a short lag; drop
    # anything more than an octave above the utterance's median pitch. Only upward: noise
    # reads as short lags, while real endings can fall far into creak.
    if keep.any():
        centre = np.median(f0[keep])
        keep &= ~(12 * np.log2(np.where(keep, f0, centre) / centre) > OCTAVE)
    f0 = np.where(keep, f0, np.nan)
    return f0, r, energy, keep


def mel_frames(x, rate):
    f = frames(x, rate)
    power = np.abs(np.fft.rfft(f, axis=1)) ** 2
    freqs = np.fft.rfftfreq(f.shape[1], 1 / rate)
    mel = lambda h: 2595 * np.log10(1 + h / 700)
    edges = np.linspace(mel(60), mel(min(8000, rate / 2)), MEL_BANDS + 2)
    hz = 700 * (10 ** (edges / 2595) - 1)
    bank = np.zeros((MEL_BANDS, len(freqs)))
    for b in range(MEL_BANDS):
        l, c, h = hz[b], hz[b + 1], hz[b + 2]
        bank[b] = np.clip(np.minimum((freqs - l) / (c - l), (h - freqs) / (h - c)), 0, None)
    return 10 * np.log10(power @ bank.T + 1e-10)


def utterance(path):
    rate, x = load(path)
    f0, r, energy, voiced = pitch_track(x, rate)
    out = {}
    # Harmonicity of voiced frames, dB (Boersma's HNR from the peak).
    if voiced.any():
        out["hnr"] = float(np.median(10 * np.log10(r[voiced] / (1 - r[voiced]))))
    # Spectral flux between consecutive voiced frames: how fast the
    # envelope moves inside voiced speech. Unstable grains raise it.
    mel = mel_frames(x, rate)
    both = voiced[1:] & voiced[:-1]
    if both.any():
        out["flux"] = float(np.mean(np.sqrt(np.mean((mel[1:] - mel[:-1])[both] ** 2, axis=1))))
    # Pauses: silent runs of MIN_PAUSE or more, inside the speech.
    loud = np.where(energy > energy.max() + SILENCE_DB)[0]
    if len(loud) > 1:
        a, b = loud[0], loud[-1]
        quiet = energy[a:b] <= energy.max() + SILENCE_DB
        runs, n = [], 0
        for q in quiet:
            if q:
                n += 1
            else:
                if n * FRAME_HOP >= MIN_PAUSE:
                    runs.append(n * FRAME_HOP)
                n = 0
        span = (b - a) * FRAME_HOP
        out["pauses_per_s"] = len(runs) / span if span > 0 else 0.0
        out["pause_ms"] = 1000 * float(np.mean(runs)) if runs else None
    # Final pitch movement over the last voiced stretch, semitones.
    vi = np.where(voiced)[0]
    if len(vi) >= 5:
        tail = vi[vi >= vi[-1] - int(TAIL_SECONDS / FRAME_HOP)]
        st = 12 * np.log2(f0[tail] / np.nanmedian(f0[vi]))
        if len(tail) >= END_FRAMES + 2:
            # Smooth with a running median so one bad frame can't fake a
            # turn, then compare the end with the tail's low and high points.
            smooth = np.array([np.median(st[max(0, i - 2):i + 3]) for i in range(len(st))])
            end = float(np.median(st[-END_FRAMES:]))
            out["rise_st"] = end - float(smooth.min())
            out["fall_st"] = end - float(smooth.max())
            out["tail_st"] = out["rise_st"] if abs(out["rise_st"]) > abs(out["fall_st"]) else out["fall_st"]
        # Pitch range: spread of the semitone contour.
        allst = 12 * np.log2(f0[vi] / np.nanmedian(f0[vi]))
        out["range_st"] = float(np.percentile(allst, 90) - np.percentile(allst, 10))
    return out


def folder(d):
    files = sorted(glob.glob(os.path.join(d, "*.wav")))
    return {os.path.basename(p): utterance(p) for p in files}


def summary(per):
    keys = sorted({k for v in per.values() for k in v})
    return {k: float(np.median([v[k] for v in per.values() if v.get(k) is not None]))
            for k in keys if any(v.get(k) is not None for v in per.values())}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("--ref")
    ap.add_argument("--questions", help="folder rendered from eval/questions.txt")
    ap.add_argument("--yesno", type=int, default=15, help="leading yes/no questions in that set")
    a = ap.parse_args()
    s = summary(folder(a.dir))
    for k, v in s.items():
        print(f"{k} {v:.3f}")
    if a.ref:
        r = summary(folder(a.ref))
        for k in s:
            if k in r and r[k] != 0:
                print(f"{k}_vs_real {s[k] / r[k]:.3f}")
    if a.questions:
        per = folder(a.questions)
        names = sorted(per)
        yn = [per[n].get("rise_st") for n in names[:a.yesno]]
        wh = [per[n].get("fall_st") for n in names[a.yesno:]]
        yn = [t for t in yn if t is not None]
        wh = [t for t in wh if t is not None]
        if yn:
            print(f"yesno_rise_rate {np.mean([t >= RISE_SEMITONES for t in yn]):.3f}")
        if wh:
            print(f"wh_fall_rate {np.mean([t <= -RISE_SEMITONES for t in wh]):.3f}")


if __name__ == "__main__":
    sys.exit(main())
