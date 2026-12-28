"""Offline 22.05 kHz measurements. All times refer to the file being measured."""

import warnings

import numpy as np
from scipy.io import wavfile

SR = 22050
VOWELS = set("AA AE AH AO AW AY EH ER EY IH IY OW OY UH UW".split())


def read(path, source=False):
    with warnings.catch_warnings():
        warnings.filterwarnings("ignore", message="Chunk.*")
        warnings.filterwarnings("error", message="Reached EOF.*")
        try:
            rate, x = wavfile.read(path)
        except wavfile.WavFileWarning as exc:
            raise ValueError(str(exc)) from exc
    if rate != SR or x.ndim != 1 or (source and x.dtype != np.int16):
        raise ValueError("Expected mono 22050 Hz, PCM16 for corpus files")
    if x.dtype == np.int16:
        x = x.astype("f") / 32768
    if x.dtype.kind != "f" or not len(x) or not np.isfinite(x).all():
        raise ValueError("Empty, invalid or unsupported audio")
    return x


def db(x):
    return 20 * np.log10(np.maximum(x, 1e-8))


def rms(x):
    return np.sqrt(np.mean(x * x)) if len(x) else 0.0


def runs(mask):
    return np.flatnonzero(np.diff(np.r_[False, mask, False])).reshape(-1, 2)


def reflection(x):
    # A delayed copy produces a *stationary* peak in the real cepstrum.
    # Use two interleaved groups of windows to suppress isolated pitches.
    y = np.diff(x)
    if len(y) < 2646 * 6:
        return 0.0, 0.0
    frames = np.lib.stride_tricks.sliding_window_view(y, 2646)[::1323]
    energy = np.mean(frames**2, axis=1)
    frames = frames[energy > energy.max() * 0.003]
    if len(frames) < 8:
        return 0.0, 0.0
    frames = frames[np.linspace(0, len(frames) - 1, min(36, len(frames)), dtype=int)]
    spec = np.abs(np.fft.rfft(frames * np.hanning(2646), 4096))
    cep = np.fft.irfft(np.log(spec + 1e-7))[:, 330:990]
    stable = np.minimum(cep[::2].mean(0), cep[1::2].mean(0))
    k = stable.argmax()
    return round(float(stable[k]), 5), round((330 + int(k)) * 1000 / SR, 2)


def inspect(x, flag):
    """Flag hard failures separately. Acoustic suspicions never discard audio."""
    peak = np.max(abs(x))
    duration = len(x) / SR
    stats = dict(seconds=round(duration, 4), peak_db=round(float(db(peak)), 1))
    if duration < 0.25 or peak < 0.0001:
        flag("unusable", 0, "Under 250 ms or essentially silent", 100)
        return stats
    clipped = runs(abs(x) >= 0.9999)
    if len(clipped):
        a, b = max(clipped, key=lambda r: r[1] - r[0])
        if b - a >= 3 or len(clipped) >= 10:
            flag(
                "clipping",
                a / SR,
                f"{b-a} consecutive full-scale samples, {len(clipped)} runs",
                100 if b - a >= 6 or np.mean(abs(x) >= 0.9999) > 0.001 else 85,
            )
    for a, b in runs(x == 0):
        if (
            b - a >= 110
            and a >= 220
            and b + 220 < len(x)
            and min(rms(x[a - 220 : a]), rms(x[b : b + 220])) > 0.008
            and max(abs(x[a - 1]), abs(x[b])) > 0.01
        ):
            flag(
                "dropout",
                a / SR,
                f"{(b-a)*1000/SR:.1f} ms of digital silence cutting speech",
                100,
            )
            break
    # Adjacent, opposite, large sample steps are characteristic of a single spike.
    d = np.diff(x)
    impulse = np.minimum(abs(d[:-1]), abs(d[1:])) * (d[:-1] * d[1:] < 0)
    # Inspect several peaks. A loud fricative may mask a click elsewhere.
    # Compare to *neighboring derivatives*, excluding the two suspect steps.
    candidates = np.flatnonzero(impulse > max(0.07, 5 * rms(d)))
    for j in candidates[np.argsort(-impulse[candidates])[:24]]:
        k = int(j) + 1
        adjacent = np.r_[d[max(0, k - 221) : k - 1], d[k + 1 : k + 221]]
        if (
            impulse[j] > 8 * rms(adjacent)
            and abs(x[k - 1] - x[k + 1]) < 0.5 * impulse[j]
        ):
            flag("spike", k / SR, f"Isolated {db(impulse[j]):.1f} dBFS step", 91)
            break
    if abs(x.mean()) > 0.01:
        flag("dc", 0, f"DC bias {x.mean():.4f}", 68)
    for t, edge in [(0, x[:220]), (duration, x[:-221:-1])]:
        if abs(edge[0]) > 0.025 or rms(edge) > 0.035:
            flag("cut", t, "Speech energy at file edge", 85)
    level = np.sqrt(np.mean(x[: len(x) // 220 * 220].reshape(-1, 220) ** 2, axis=1))
    floor, typical = db(np.percentile(level, [8, 85]))
    score, delay = reflection(x)
    stats.update(
        speech_db=round(float(typical), 1),
        floor_db=round(float(floor), 1),
        cepstral_peak=score,
        delay_ms=delay,
    )
    # Period multiples of low voices concentrate at the short-delay edge.
    if score > (0.020 if delay < 18 or duration < 2 else 0.014):
        flag(
            "reflection",
            None,
            f"Persistent {delay} ms peak ({score:.3f}), possible delayed copy",
            80,
        )
    if floor > -43 and typical - floor < 20:
        flag(
            "noise",
            None,
            f"Quiet frames {floor:.1f} dBFS, range {typical-floor:.1f} dB",
            58,
        )
    if typical < -42:
        flag("quiet", None, f"Speech level {typical:.1f} dBFS", 78)
    return stats


def pitch(x):
    """Normalized autocorrelation with overlap correction on 40 ms windows."""
    frames = np.lib.stride_tricks.sliding_window_view(x, 882)[::110].astype(float)
    frames -= frames.mean(1, keepdims=True)
    power = np.cumsum(np.pad(frames**2, ((0, 0), (1, 0))), axis=1)
    corr = np.fft.irfft(abs(np.fft.rfft(frames, 2048)) ** 2)[:, :321]
    corr /= np.sqrt(
        np.maximum(1e-15, (power[:, -1:] - power[:, :321]) * power[:, 882:561:-1])
    )
    local = (corr[:, 1:-1] > corr[:, :-2]) & (corr[:, 1:-1] >= corr[:, 2:])
    peaks = np.where(local, corr[:, 1:-1], -1)[:, 55:309]
    ix = np.argmax(peaks >= peaks.max(1, keepdims=True) - 0.085, axis=1)
    quality = peaks[np.arange(len(ix)), ix]
    f0 = np.where((quality > 0.48) & (power[:, -1] > 0.0035), SR / (ix + 56), np.nan)
    return (441 + np.arange(len(ix)) * 110) / SR, f0


def prosody(x, phones, text, flag, joins=()):
    """Phones are (symbol, word, start, end). Only use unstretched timing."""
    times, f0 = pitch(x)
    voiced = f0[np.isfinite(f0)]
    if len(voiced) < 12:
        flag("unvoiced", None, "Too few periodic frames to estimate pitch", 80)
        return
    center = np.median(voiced)
    level = db(
        np.percentile(
            np.sqrt(np.mean(x[: len(x) // 441 * 441].reshape(-1, 441) ** 2, 1)), 85
        )
    )
    vowels = []
    for i, (p, w, a, b) in enumerate(phones):
        ms = (b - a) * 1000
        y = x[round(a * SR) : round(b * SR)]
        note = f"{w} ({p})"
        if p == "sil" and 0 < i < len(phones) - 1 and ms > 290:
            before = phones[i - 1][1]
            if not any(before.lower() + s in text.lower() for s in ".?!"):
                flag("pause", a, f"{ms:.0f} ms after {before}", 63)
        if p in ("K", "T", "P", "S", "SH", "Z") and len(y) > 220:
            hf = np.diff(y)
            burst = (
                db(
                    np.max(
                        np.sqrt(
                            np.mean(hf[: len(hf) // 110 * 110].reshape(-1, 110) ** 2, 1)
                        )
                    )
                )
                - level
            )
            if burst > 9:
                flag(
                    "harsh",
                    a,
                    f"{note} high-frequency burst {burst:+.1f} dB vs speech",
                    65,
                )
        if p not in VOWELS:
            continue
        if ms > 310 or (
            p in ("IY", "UW", "AY", "EY", "OW", "AW", "OY")
            and ms < 55
            and w.lower()
            not in ("to", "the", "you", "a", "me", "we", "he", "she", "be")
        ):
            flag("duration", a, f"{note} vowel lasts {ms:.0f} ms", 72)
        v = f0[(times >= a + 0.01) & (times < b - 0.01)]
        good = v[np.isfinite(v)]
        if len(v) >= 12 and len(good) < len(v) * 0.32 and db(rms(y)) > level - 14:
            flag("irregular", a, f"{note} weak periodicity over a strong vowel", 62)
        if len(good) >= 6:
            st = 12 * np.log2(np.median(good) / center)
            vowels.append((a, w, st, db(rms(y))))
            if st > 6 or st < -9:
                flag("pitch", a, f"{note} {st:+.1f} semitones vs phrase median", 76)
            if (
                len(good) >= 12
                and np.percentile(good, 85) / np.percentile(good, 15) > 1.45
            ):
                flag("wobble", a, f"{note} large pitch swing or tracking error", 67)
    # Measure change *across* a splice, away from edges of the vowel.
    for t in joins:
        if not any(p in VOWELS and a + 0.027 < t < b - 0.027 for p, _, a, b in phones):
            continue
        k = round(t * SR)
        jump = db(rms(x[k : k + 550])) - db(rms(x[k - 550 : k]))
        if abs(jump) > 9:
            flag("join_level", t, f"Level step {jump:+.1f} dB across vowel join", 79)
        before = f0[(times >= t - 0.035) & (times <= t - 0.010)]
        after = f0[(times >= t + 0.010) & (times <= t + 0.035)]
        if min(np.isfinite(before).sum(), np.isfinite(after).sum()) >= 3:
            diff = 12 * np.log2(np.nanmedian(after) / np.nanmedian(before))
            if abs(diff) > 4:
                flag(
                    "join_pitch",
                    t,
                    f"Pitch step {diff:+.1f} semitones across vowel join",
                    78,
                )
    for prev, cur, nxt in zip(vowels, vowels[1:], vowels[2:]):
        if (
            4.5 < cur[2] <= 6
            and cur[2] - prev[2] > 1.5
            and cur[2] - nxt[2] > 5.5
            and nxt[0] - prev[0] < 0.75
        ):
            flag(
                "pitch",
                cur[0],
                f"{cur[1]} local pitch peak, falls {cur[2]-nxt[2]:.1f} semitones",
                76,
            )
    for left, mid, right in zip(vowels, vowels[1:], vowels[2:]):
        if right[0] - left[0] < 0.85 and min(left[3], right[3]) - mid[3] > 12:
            flag("level", mid[0], f"{mid[1]} vowel over 12 dB below both neighbors", 55)
    if len(vowels) >= 3:
        delta = vowels[-1][2] - vowels[-2][2]
        if (text.endswith(".") and delta > 4) or (
            text.endswith("?")
            and text.split()[0].lower() in ("do", "can", "would", "is", "are", "did")
            and delta < -3
        ):
            flag(
                "ending", vowels[-1][0], f"Last vowel moves {delta:+.1f} semitones", 61
            )


def onsets(x, phones, links, joins, flag):
    """Inspect word starts using the unstretched phone times and selection trace."""
    # The first unit has no preceding splice. Subsequent discontinuities
    # and the renderer's join times are in exactly the same order.
    cuts = (i for i in range(1, len(links)) if links[i]["joined"])
    splice = dict(zip(cuts, joins, strict=True))
    for i in range(1, len(phones) - 1):
        p, word_id, a, b = phones[i]
        previous, previous_id, start, _ = phones[i - 1]
        following, next_id, _, end = phones[i + 1]
        if word_id == previous_id or word_id != next_id or word_id == "-":
            continue
        word = links[i]["target"]
        if p in ("L", "R") and previous in VOWELS and following in VOWELS:
            # A drawn-out initial liquid can sound like a spare syllable.
            # Leave room for a deliberately slow word or a long preceding vowel.
            if b - a >= 0.140 and b - a >= 0.9 * (end - b) and a - start <= 0.090:
                flag(
                    "long_onset",
                    a,
                    f"{word} starts with {1000*(b-a):.0f} ms of {p} before a "
                    f"{1000*(end-b):.0f} ms vowel",
                    88,
                )
            continue
        if p not in ("S", "SH") or i not in splice:
            continue
        # A splice inside the hiss discards the donor's ending. Only a
        # splice at the far edge can carry that transition into the next phone.
        if abs(splice[i] - b) > 1 / SR:
            continue
        donor = links[i - 1]["following"]
        if donor not in VOWELS or donor == following:
            continue
        y = x[round(a * SR) : round(b * SR)]
        if len(y) < 880:
            continue
        # Smooth over eight samples to attenuate hiss. Compare the final
        # 10 ms with the preceding three windows, all inside this one phone.
        frames = y[-880:].reshape(4, 220)
        levels = [db(rms(np.convolve(f, np.ones(8) / 8, mode="valid"))) for f in frames]
        rise = levels[-1] - np.median(levels[:-1])
        if rise < 10 or levels[-1] < -48:
            continue
        # A different vowel may color the onset. Before a voiceless stop
        # a strong vowel-like pulse can instead introduce an extra syllable.
        severe = following in ("P", "T", "K") and rise >= 16 and levels[-1] >= -38
        flag(
            "vowel_leak" if severe else "onset_join",
            b - 0.005,
            f"{word} uses {p} from {links[i-1]['next_word']} before {following}. "
            f"The recording leads into {donor}. Low-frequency level rose "
            f"{rise:.0f} dB in the last 10 ms of {p}",
            96 if severe else 88,
        )
