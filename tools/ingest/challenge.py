"""Measure paired detections on user-supplied speech. Never writes modified audio."""

import argparse
import json
from collections import Counter
from pathlib import Path

import numpy as np

from acoustics import SR, inspect, read


def check(x):
    flags = {}
    stats = inspect(x, lambda code, t, *_: flags.setdefault(code, t))
    return flags, stats


def trials(x):
    # Pick a strong region without relying on a particular text or speaker.
    power = np.convolve(np.abs(x[::22]), np.ones(50), "same")
    i = int(np.argmax(power[100:-100]) + 100) * 22
    for code in ["dropout", "spike", "clipping", "cut"]:
        y = x.copy()
        if code == "dropout":
            j = i + np.argmax(
                np.minimum(abs(x[i - 1 : i + 220]), abs(x[i + 330 : i + 551]))
            )
            y[j : j + 330] = 0
        elif code == "spike":
            j = i + abs(x[i : i + 440]).argmin()
            y[j] = -0.85 if y[j] > 0 else 0.85
        elif code == "clipping":
            y = np.clip(y * 1.6 / max(abs(y)), -1, 1)
        elif code == "cut":
            y = y[i + abs(x[i : i + 441]).argmax() :]
        yield code, code, y, None
    for delay in (17, 23, 34):
        n = round(SR * delay / 1000)
        for gain in (0.04, 0.08, 0.16):
            y = x + gain * np.pad(x[:-n], (n, 0))
            yield f"copy_{delay}ms_{gain}", "reflection", y, delay


def evaluate(corpus, n):
    paths = sorted((corpus / "wavs").glob("*.wav"))
    if len(paths) < n or n < 1:
        raise ValueError("Supply at least N recordings")
    detected, baseline = Counter(), Counter()
    used = []
    for path in np.random.default_rng(42).permutation(paths):
        x = read(path, source=True)
        if not 3 * SR <= len(x) <= 15 * SR or abs(x).max() < 0.12:
            continue
        used.append(path.stem)
        clean, _ = check(x)
        for name, code, y, delay in trials(x):
            result, stats = check(y)
            detected[name] += int(
                code in result
                and (delay is None or abs(stats["delay_ms"] - delay) < 0.1)
            )
            baseline[name] += int(code in clean)
        if len(used) == n:
            break
    if len(used) != n:
        raise ValueError("Insufficient eligible 3–15 second speech clips")
    return dict(n=n, ids=used, detected=detected, untouched_flags=baseline)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("corpus", type=Path)
    p.add_argument("-n", type=int, default=50)
    args = p.parse_args()
    print(json.dumps(evaluate(args.corpus, args.n), indent=2))
