"""Scan and stage a corpus, build a voice, and score rendered speech."""

import csv
import json
import re
import shutil
import subprocess
import struct
from pathlib import Path
from functools import cache

import numpy as np

from acoustics import SR, VOWELS, db, inspect, onsets, prosody, read, rms

ROOT = Path(__file__).resolve().parents[2]
BUILDER = ROOT / ".build/release/voicebuild"


def save(path, obj):
    path.write_text(
        json.dumps(obj, ensure_ascii=False, indent=2, allow_nan=False) + "\n"
    )


def run(log, *cmd):
    with log.open("a") as f:
        print("$", *cmd, file=f, flush=True)
        result = subprocess.run(
            list(map(str, cmd)), stdout=subprocess.PIPE, stderr=f, text=True
        )
        print(result.stdout, file=f)
        result.check_returncode()
        return result.stdout


def prepare(out, build):
    log = out / "commands.log"
    if build:
        run(
            log,
            "swift",
            "build",
            "--package-path",
            ROOT,
            "-c",
            "release",
            "--product",
            "voicebuild",
        )
    sdk = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
    run(
        log,
        "swiftc",
        "-O",
        "-parse-as-library",
        "-sdk",
        sdk,
        "-target",
        subprocess.check_output(["uname", "-m"], text=True).strip()
        + "-apple-macosx26.0",
        ROOT / "tools/asr/main.swift",
        "-Xlinker",
        "-sectcreate",
        "-Xlinker",
        "__TEXT",
        "-Xlinker",
        "__info_plist",
        "-Xlinker",
        ROOT / "tools/asr/Info.plist",
        "-o",
        out / "asr",
    )


def recognize(out, files):
    result = {}
    for i in range(0, len(files), 64):
        batch = files[i : i + 64]
        for row in run(out / "commands.log", out / "asr", *batch).splitlines():
            name, text = row.split("\t", 1)
            if text.startswith("<error:"):
                raise ValueError(row)
            result[name] = text
        if any(p.name not in result for p in batch):
            raise ValueError("Missing speech recognition output")
    return result


def words(text):
    nums = "zero one two three four five six seven eight nine ten eleven twelve".split()
    aliases = dict(enumerate(nums))
    tokens = re.findall("[a-z0-9]+", text.lower().replace("'", "").replace("’", ""))
    return [
        aliases.get(int(w), w) if w.isdigit() else {"sara": "sarah"}.get(w, w)
        for w in tokens
    ]


def edits(reference, heard):
    """Minimum word edits with positions for linking to synthesized phones."""
    a, b = words(reference), words(heard)
    prev = [[(0, "+", w) for w in b[:j]] for j in range(len(b) + 1)]
    for i, w in enumerate(a):
        row = [prev[0] + [(i, w, "-")]]
        for j, v in enumerate(b):
            row.append(
                prev[j]
                if w == v
                else min(
                    prev[j] + [(i, w, v)],
                    prev[j + 1] + [(i, w, "-")],
                    row[j] + [(i + 1, "+", v)],
                    key=len,
                )
            )
        prev = row
    return prev[-1]


def item(key, path, text, stage):
    return dict(id=key, path=str(path), text=text, stage=stage, issues=[])


def flagger(rec):
    def flag(code, time, reason, priority):
        rec["issues"].append(
            dict(
                code=code,
                time=None if time is None else round(float(time), 4),
                reason=reason,
                priority=priority,
            )
        )

    return flag


@cache
def pronunciations():
    # Source spelling differences such as lira/lire have no acoustic evidence
    # if the dictionary contains exactly the same single pronunciation.
    lexicon = ROOT / "corpora/cmudict/cmudict.dict"
    result = {}
    if lexicon.is_file():
        for line in lexicon.read_text().splitlines():
            fields = line.partition("#")[0].split()
            if len(fields) < 2:
                continue
            key = fields[0].split("(")[0]
            value = " ".join(fields[1:])
            result[key] = value if result.get(key, value) == value else None
    return result


def transcript(rec, heard, phones=None):
    rec["heard"] = heard
    diff = edits(rec["text"], heard)
    if diff and rec["stage"] == "source":
        lex = pronunciations()
        diff = [(i, a, b) for i, a, b in diff if not lex.get(a) or lex[a] != lex.get(b)]
    rec["errors"] = len(diff)
    rec["words"] = len(words(rec["text"]))
    for i, exp, got in diff:
        when = None
        if phones:
            when = next((a for _, idx, a, _ in phones if idx == str(i)), None)
        note = f"Expected {exp}, heard {got}"
        if exp == "+":
            note = f"Extra “{got}” before word {i+1}"
        if got == "-":
            note = f"Missing “{exp}” at word {i+1}"
        priority = (
            87
            if rec["stage"] != "source"
            else (81 if i >= rec["words"] - 2 or i <= 1 else 48)
        )
        flagger(rec)("transcript", when, note, priority)
        rec["issues"][-1]["word_index"] = i
    if len(diff) >= max(3, rec["words"] * 0.35) or not words(heard):
        flagger(rec)("mismatch", None, "Major transcript disagreement", 94)


def stage(out, corpus, exclude):
    target = out / "input"
    (target / "wavs").mkdir(parents=True)
    records, metadata, sidecars, pending = {}, {}, {}, []
    for line in (corpus / "metadata.csv").read_text(encoding="utf-8-sig").splitlines():
        key, raw, text = line.split("|")
        if (
            not re.fullmatch(r"[A-Za-z0-9_-]+", key)
            or key.lower() in metadata
            or not words(text)
        ):
            raise ValueError(f"Invalid or duplicate metadata ID or empty text: {key}")
        metadata[key.lower()] = line
        path = corpus / "wavs" / (key + ".wav")
        rec = records[key] = item(key, path, text, "source")
        flag = flagger(rec)
        if key in exclude:
            flag("excluded", None, "Excluded by reviewer", 100)
            continue
        try:
            x = read(path, source=True)
        except (OSError, ValueError, EOFError, IndexError, struct.error) as e:
            flag("format", None, str(e), 100)
            continue
        rec.update(inspect(x, flag))
        if any(t["priority"] == 100 for t in rec["issues"]):
            continue
        side = path.resolve().parents[1] / "segments.tsv"
        if side not in sidecars:
            sidecars[side] = (
                {
                    r[0]: r
                    for r in (s.split("\t") for s in side.read_text().splitlines())
                }
                if side.exists()
                else {}
            )
        row = sidecars[side].get(key)
        if row and len(row) == 6 and row[4] == text:
            rec["source_start"] = float(row[1])
            transcript(rec, row[5])
        else:
            pending.append(path)
    if not records or exclude - records.keys():
        raise ValueError("Empty corpus or unknown exclusion IDs")
    print(
        f"{len(records)} sources scanned. Transcribing {len(pending)} uncached clips.",
        flush=True,
    )
    for name, heard in recognize(out, pending).items():
        transcript(records[Path(name).stem], heard)
    levels = [r["speech_db"] for r in records.values() if "speech_db" in r]
    center = np.median(levels) if levels else 0
    with (target / "metadata.csv").open("w") as f:
        for key, r in records.items():
            if "speech_db" in r and abs(r["speech_db"] - center) > 9:
                flagger(r)(
                    "balance",
                    None,
                    f"Speech {r['speech_db']-center:+.1f} dB vs corpus median",
                    66,
                )
            r["quarantined"] = any(
                t["priority"] == 100 or t["code"] == "mismatch" for t in r["issues"]
            )
            if not r["quarantined"]:
                print(metadata[key.lower()], file=f)
                (target / "wavs" / (key + ".wav")).symlink_to(Path(r["path"]).resolve())
    save(out / "sources.json", list(records.values()))
    return records


def build_voice(out, model, records):
    d = ROOT / "corpora/cmudict/cmudict.dict"
    lts = ROOT / "build/lts.plist"
    inp, dest, align = out / "input", out / "voice", out / "align/alignments.tsv"

    def call(*args):
        return run(out / "commands.log", BUILDER, *args)

    if not lts.is_file():
        lts = out / "lts.plist"
        call("lts", d, lts)
    call("align", inp, d, lts, align.parent, *(["--model", model] if model else []))
    groups = alignments(align, records, False)
    save(out / "sources.json", list(records.values()))
    rejected = {key for key, r in records.items() if r["quarantined"]}
    if rejected:
        # Keep the original alignment in align/. All consumers of the new
        # pool, including word-keys, must use the same compacted order.
        selected = out / "selected.tsv"
        with align.open() as source, selected.open("w") as target:
            for line in source:
                if line.split("\t", 1)[0] not in rejected:
                    target.write(line)
        align = selected
        groups = [(key, phones) for key, phones in groups if key not in rejected]
        meta = inp / "metadata.csv"
        meta.write_text(
            "".join(
                line
                for line in meta.read_text().splitlines(True)
                if line.split("|", 1)[0] not in rejected
            )
        )
        for key in rejected:
            link = inp / "wavs" / (key + ".wav")
            if link.is_symlink():
                link.unlink()
    save(out / "voice-input.json", dict(alignments=str(align), count=len(groups)))
    if not groups:
        return None, []
    result = call("voice", inp, align, dest)
    if "skipped 0" not in result or "wrote 0 units" in result:
        raise ValueError("Voice builder skipped input or produced no units")
    for file in (d, lts):
        shutil.copyfile(file, dest / file.name)
    shutil.copyfile(d.parent / "LICENSE", dest / "cmudict-LICENSE")
    call("word-keys", dest, align)
    for mode, name in [
        ("duration", "durations"),
        ("break", "breaks"),
        ("intonation", "intonation"),
    ]:
        call(mode + "-fit", d, lts, dest / (name + ".plist"), inp, align)
    return dest, groups


def alignments(path, records, existing):
    # IDs are in alignment order. Filtering an installed database can leave holes.
    groups = {}
    with path.open() as f:
        for line in f:
            if line.startswith("#") or not line.strip():
                continue
            key, idx, word, p, a, _, _, b = line.rstrip("\r\n").split("\t")
            if key in groups and key != next(reversed(groups)):
                raise ValueError(f"Non-contiguous alignment ID {key}")
            start, end = int(a) * 221 / SR, int(b) * 221 / SR
            if start < 0 or end <= start:
                raise ValueError(f"Bad phone interval in {key}")
            groups.setdefault(key, []).append((p.rstrip("012"), word, start, end, idx))
    if not groups:
        raise ValueError("Empty alignments")
    for key, r in records.items():
        if key not in groups and not r["quarantined"]:
            flagger(r)("unaligned", None, "Missing alignment", 95)
    if not existing and groups.keys() - records.keys():
        raise ValueError("Unexpected alignment IDs")
    for key, phones in groups.items():
        if key not in records:
            if records:
                raise ValueError(f"Alignment ID missing from corpus: {key}")
            continue
        r = records[key]
        for p, w, a, b, idx in phones:
            for issue in r["issues"]:
                if (
                    issue["code"] == "transcript"
                    and issue["time"] is None
                    and idx == str(issue["word_index"])
                ):
                    issue["time"] = round(a, 4)
            if p in VOWELS and (b - a > 0.44 or (b - a < 0.026 and p != "AH")):
                flagger(r)(
                    "alignment", a, f"{w} ({p}) aligned to {(b-a)*1000:.0f} ms", 56
                )
        # An unexplained word near a quiet final vowel can mean that the
        # aligner assigned room tone to a syllable that was never spoken.
        last = next((ph for ph in reversed(phones) if ph[0] != "sil"), None)
        if (
            last
            and last[0] in VOWELS
            and not r["quarantined"]
            and any(t.get("word_index") == r["words"] - 1 for t in r["issues"])
        ):
            p, w, a, b, _ = last
            x = read(r["path"])
            relative = db(rms(x[round(a * SR) : round(b * SR)])) - r["speech_db"]
            if relative < -18 and b - a < 0.10:
                flagger(r)(
                    "weak_tail",
                    a,
                    f"{w} ({p}) is {relative:.1f} dB below speech with a final word mismatch",
                    96,
                )
                r["quarantined"] = True
        if abs(phones[-1][3] - r.get("seconds", phones[-1][3])) > 0.1:
            flagger(r)(
                "length", None, "Alignment and audio length differ by over 100 ms", 90
            )
    return list(groups.items())


def trace(path, groups):
    links = []
    with path.open() as f:
        for row in csv.DictReader(f, delimiter="\t"):
            u, p = int(row["utterance"]), int(row["position"])
            key, source = groups[u]
            if u < 0 or p < 0 or int(row["leftIndex"]) != len(links):
                raise ValueError("Invalid selection trace")
            if (source[p][0], source[p + 1][0]) != (row["left"], row["right"]):
                raise ValueError(f"Voice and alignment disagree at {key}, phone {p}")
            links.append(
                dict(
                    id=key,
                    pos=p,
                    start=round(source[p][2], 4),
                    word=source[p][1],
                    end=round(source[p + 1][3], 4),
                    next_word=source[p + 1][1],
                    following=source[p + 2][0] if p + 2 < len(source) else None,
                    indices=[source[p][4], source[p + 1][4]],
                    joined=row["continued"] == "false",
                    target=row["leftWord"],
                )
            )
    return links


def render_trace(path, groups):
    rows = [s.split() for s in path.with_suffix(".phones.tsv").read_text().splitlines()]
    phones = [(p, w, float(a), float(b)) for p, w, a, b in rows]
    links = trace(path.with_suffix(".units.tsv"), groups)
    if not links or len(links) + 1 != len(phones):
        raise ValueError(f"Incomplete trace in {path}")
    joins = [float(t) for t in path.with_suffix(".joins.txt").read_text().splitlines()]
    if any(not np.isfinite(t) or t < 0 for t in joins) or any(
        not (0 <= a <= b < float("inf")) for _, _, a, b in phones
    ):
        raise ValueError(f"Invalid timing trace in {path}")
    return phones, links, joins


def render_batch(out, voice, settings, prompts, rate, stage, builder):
    folder = out / stage
    log = run(
        out / "commands.log",
        builder,
        "batch",
        voice,
        voice / "cmudict.dict",
        voice / "lts.plist",
        out / "probes.txt",
        folder,
        "--rate",
        rate,
        "--phones",
        "--trace",
        *(v for value in settings for v in ["--set", value]),
    )
    files = [folder / f"{i+1:03}.wav" for i in range(len(prompts))]
    return files, log


def render(out, voice, groups, settings, prompts, records):
    samples = []
    for rate, stage in [("1", "normal"), ("1.6", "fast")]:
        print(
            f"Rendering and recognizing {len(prompts)} probes at {rate}x.", flush=True
        )
        files, log = render_batch(out, voice, settings, prompts, rate, stage, BUILDER)
        asr = recognize(out, files)
        for i, path in enumerate(files):
            r = item(path.stem, path, prompts[i], stage)
            flag = flagger(r)
            x = read(path)
            r.update(inspect(x, flag))
            phones, links, joins = render_trace(path, groups)
            transcript(r, asr[path.name], phones if rate == "1" else None)
            for diag in re.findall(rf"diagnostic {i+1}: (.*)", log):
                flag("selection", None, diag, 89)
            if rate == "1.6":
                # The time stretcher changes phone times. Match the *word*
                # to the normal-speed probe and never report a guessed time.
                normal = samples[i]
                new = [
                    e["reason"]
                    for e in r["issues"]
                    if e["code"] == "transcript"
                    and not any(n["reason"] == e["reason"] for n in normal["issues"])
                ]
                if new:
                    flag("rate_loss", None, "Only at 1.6× — " + " / ".join(new), 90)
            if rate == "1" and len(x) >= 882:
                named = [
                    (p, link["target"], a, b)
                    for (p, _, a, b), link in zip(phones, links)
                ]
                onsets(x, phones, links, joins, flag)
                prosody(x, named + [phones[-1]], r["text"], flag, joins)
                for issue in r["issues"]:
                    if issue["time"] is not None:
                        j = next(
                            (
                                k
                                for k, (_, _, a, b) in enumerate(phones)
                                if a - 0.0001 <= issue["time"] < b - 0.0001
                            ),
                            len(phones) - 1,
                        )
                        issue["units"] = links[max(0, j - 1) : j + 1]
                for j, link in enumerate(links):
                    src = records.get(link["id"])
                    if src and (
                        src["quarantined"]
                        or any(
                            e["code"] == "transcript"
                            and e["priority"] >= 81
                            and str(e["word_index"]) in link["indices"]
                            for e in src["issues"]
                        )
                    ):
                        flag(
                            "suspect_source",
                            phones[j][2],
                            f"Review source {link['id']} for {link['target']}",
                            83,
                        )
                        r["issues"][-1]["units"] = [link]
            samples.append(r)
    return samples
