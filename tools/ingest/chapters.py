"""Prepare English chapter pairs with local word timings and quiet cuts."""

import difflib
import re
import tempfile
import unicodedata
from pathlib import Path

import numpy as np
from scipy.io import wavfile

from pipeline import SR, run, save


def tokens(text):
    text = unicodedata.normalize("NFKD", text.replace("’", "'"))
    text = "".join(c for c in text if not unicodedata.combining(c))
    return re.findall(r"[a-zA-Z0-9]+(?:'[a-zA-Z]+)*[.,!?:;]*", text)


def cuts(x, timed, ref):
    def norm(token):
        return re.sub("[^a-z0-9]", "", token.lower())

    heard = [norm(t[2]) for t in timed]
    book = list(map(norm, ref))
    mapping = {}
    matcher = difflib.SequenceMatcher(None, heard, book)
    for op, i, j, k, last in matcher.get_opcodes():
        if op == "equal":
            mapping.update((q, k + q - i) for q in range(i, j))
        elif max(j - i, last - k) < 100:
            local = difflib.SequenceMatcher(
                None, heard[i:j], book[k:last], autojunk=False
            )
            for a, b, n in local.get_matching_blocks():
                mapping.update((i + a + q, k + b + q) for q in range(n))
    # Compute the envelope in blocks, retaining native PCM and gain.
    frame = 220
    frames = x[: len(x) // frame * frame].reshape(-1, frame)
    power = np.concatenate(
        [
            np.mean(block.astype("f") ** 2, axis=1)
            for block in np.array_split(frames, 32)
            if len(block)
        ]
    )
    sm = np.sqrt(np.convolve(power, np.ones(6) / 6, mode="same"))
    quiet = max(24, np.percentile(sm, 70) * 0.065)

    def trough(lo, hi):
        a = max(4, int(lo / frame))
        b = min(len(sm) - 4, int(hi / frame))
        if b > a:
            k = a + int(sm[a:b].argmin())
            if sm[k] < quiet:
                return k * frame
        return None

    breaks = {}
    for i in range(len(timed) + 1):
        a = timed[i - 1][1] if i else 0
        b = timed[i][0] if i < len(timed) else len(x)
        if (
            0 < i < len(timed)
            and b - a < 0.1 * SR
            and timed[i - 1][2][-1] not in ".?!,;"
        ):
            continue
        if b - a > 0.38 * SR:
            end = trough(a - 0.04 * SR, a + 0.19 * SR)
            begin = trough(b - 0.19 * SR, b + 0.04 * SR)
        else:
            end = begin = trough(a - 0.045 * SR, b + 0.045 * SR)
        if end is not None or begin is not None:
            breaks[i] = end, begin
    keys = sorted(breaks)
    used = 0
    for k, i in enumerate(keys):
        a = breaks[i][1]
        if i < used or a is None or i not in mapping:
            continue
        candidates = []
        for j in keys[k + 1 :]:
            b = breaks[j][0]
            if b is None or (b - a) > 13.5 * SR:
                break
            if j - 1 in mapping and j - i >= 2 and (b - a) >= 1.1 * SR:
                score = abs((b - a) / SR - 6.8) - 2.8 * (timed[j - 1][2][-1] in ".?!")
                candidates.append((score, j, b))
            if (
                j == len(timed)
                or breaks[j][1] is None
                or timed[j][0] - timed[j - 1][1] > 1.25 * SR
            ):
                break
        for _, j, b in sorted(candidates):
            matches = sum(q in mapping for q in range(i, j))
            lo, hi = mapping[i], mapping[j - 1] + 1
            if matches < 0.80 * max(j - i, hi - lo) or abs(hi - lo - (j - i)) > max(
                1, 0.12 * (j - i)
            ):
                continue
            text = " ".join(ref[lo:hi])
            if re.search(r"\d", text):
                continue
            yield a, b, text, " ".join(t[2] for t in timed[i:j]), matches / (j - i)
            used = j
            break


def segment(out, directory):
    corpus = out / "corpus"
    (corpus / "wavs").mkdir(parents=True)
    summary = []
    with (corpus / "metadata.csv").open("w") as meta, (corpus / "segments.tsv").open(
        "w"
    ) as side:
        for n, text in enumerate(sorted(directory.glob("*.txt")), 1):
            audio = [
                p
                for p in directory.iterdir()
                if p.stem == text.stem
                and p.suffix.lower() in (".mp3", ".wav", ".flac", ".m4a", ".aiff")
            ]
            if len(audio) != 1:
                raise ValueError(f"Expected one audio file matching {text.name}")
            print("Segmenting", text.name, flush=True)
            with tempfile.TemporaryDirectory(dir=out) as tmp:
                run(
                    out / "commands.log",
                    "ffmpeg",
                    "-nostdin",
                    "-loglevel",
                    "error",
                    "-xerror",
                    "-threads",
                    "1",
                    "-i",
                    audio[0],
                    "-vn",
                    "-ac",
                    "1",
                    "-ar",
                    SR,
                    "-c:a",
                    "pcm_s16le",
                    "-f",
                    "segment",
                    "-segment_time",
                    "180",
                    "-reset_timestamps",
                    "1",
                    Path(tmp) / "%05d.wav",
                )
                chunks = sorted(Path(tmp).glob("*.wav"))
                output = run(out / "commands.log", out / "asr", "--timings", *chunks)
                timings = []
                offsets = {}
                pieces = []
                offset = 0
                for file in chunks:
                    offsets[file.name] = offset
                    rate, pcm = wavfile.read(file, mmap=True)
                    if rate != SR or pcm.ndim != 1:
                        raise ValueError(file)
                    offset += len(pcm)
                    pieces.append(pcm)
                for line in output.splitlines():
                    file, a, b, phrase = line.split("\t")
                    parts = tokens(phrase)
                    for j, token in enumerate(parts):

                        def at(q):
                            return offsets[file] + round(
                                (float(a) + (float(b) - float(a)) * q / len(parts)) * SR
                            )

                        timings.append((at(j), at(j + 1), token))
                samples = np.concatenate(pieces)
                count = kept = 0
                for a, b, label, heard, confidence in cuts(
                    samples, timings, tokens(text.read_text(encoding="utf-8-sig"))
                ):
                    # Starting sample anchors the ID even if previous cuts change.
                    key = f"C{n:04}-{a:010}"
                    wavfile.write(corpus / "wavs" / (key + ".wav"), SR, samples[a:b])
                    print(key, label, label, sep="|", file=meta)
                    print(
                        key,
                        f"{a/SR:.4f}",
                        f"{b/SR:.4f}",
                        f"{confidence:.3f}",
                        label,
                        heard,
                        sep="\t",
                        file=side,
                    )
                    count += 1
                    kept += b - a
                if count == 0:
                    raise ValueError(f"No reliable text matches for {text.name}")
                summary.append(
                    dict(
                        chapter=n,
                        path=str(audio[0]),
                        clips=count,
                        seconds=offset / SR,
                        kept_seconds=kept / SR,
                        coverage=kept / offset,
                    )
                )
                save(out / "chapters.json", summary)
                del samples, pieces
    if not summary:
        raise ValueError("No matching chapter transcripts")
    return corpus
