#!/usr/bin/env python3
"""One scorecard row per rendered version, appended to eval/history.tsv.

    scorecard.py TAG [--config "--set ..."] [--note TEXT] [--print-only]

Reads what eval/scorecard.sh (or the older scripts) left in build/:
  build/big/TAG/*.wav, build/big/TAG.wer, build/big/TAG/words.tsv
  build/eval/big-TAG.tsv            per-sentence evaluator scores
  build/sweep/TAG-{sentences,heldout,questions,written}.tsv
and scores the signal against build/big/real. A missing input leaves its
columns empty rather than guessing.
"""
import argparse
import datetime
import os
import re
import subprocess
import sys
import wave

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import metrics  # noqa: E402

HISTORY = "eval/history.tsv"
REAL = "build/big/real"
SMALL_SETS = [("sentences", "eval/sentences.txt"), ("heldout", "eval/heldout.txt"),
              ("questions", "eval/questions.txt"), ("written", "eval/written-spoken.txt")]
COLUMNS = [
    "date", "commit", "tag",
    # Clarity
    "errors_big", "errors_small", "errors_total",
    # Short iPhone interface strings, as VoiceOver reads them
    "errors_ui",
    # Intonation
    "pitch_corr", "range_vs_real", "final_fall_st", "real_final_fall_st",
    "yesno_rise", "wh_fall", "yesno30_rise", "wh30_fall",
    # Fluency
    "rough_joins_per_s", "pauses_per_s_vs_real", "pause_ms_vs_real",
    # Metallic: harmonicity above real speech, dB (positive = buzzier)
    "hnr_excess_db", "flux_vs_real",
    "config", "note",
]


def errors(wer_text):
    m = re.search(r"\((\d+)/\d+ words\)", wer_text)
    return int(m.group(1)) if m else None


def run_wer(ref, hyp):
    if not os.path.exists(hyp):
        return None
    out = subprocess.run([sys.executable, "eval/wer.py", ref, hyp], capture_output=True, text=True).stdout
    return errors(out.strip().splitlines()[-1] if out.strip() else "")


def seconds(folder):
    total = 0.0
    for name in os.listdir(folder):
        if name.endswith(".wav"):
            try:
                with wave.open(os.path.join(folder, name)) as w:
                    total += w.getnframes() / w.getframerate()
            except wave.Error:   # float WAV: fall back to scipy
                rate, x = metrics.wavfile.read(os.path.join(folder, name))
                total += len(x) / rate
    return total


def fmt(v):
    if v is None:
        return ""
    return f"{v:.3f}" if isinstance(v, float) else str(v)


def row(tag, config, note):
    r = {"date": datetime.date.today().isoformat(), "tag": tag, "config": config, "note": note}
    r["commit"] = subprocess.run(["git", "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    big = f"build/big/{tag}"
    if os.path.exists(f"{big}.wer"):
        r["errors_big"] = errors(open(f"{big}.wer").read().strip().splitlines()[-1])
    small = [run_wer(ref, f"build/sweep/{tag}-{s}.tsv") for s, ref in SMALL_SETS]
    if all(e is not None for e in small):
        r["errors_small"] = sum(small)
    r["errors_ui"] = run_wer("eval/ui-spoken.txt", f"build/sweep/{tag}-ui.tsv")
    if r.get("errors_big") is not None and r.get("errors_small") is not None:
        r["errors_total"] = r["errors_big"] + r["errors_small"]
    ev = f"build/eval/big-{tag}.tsv"
    if os.path.exists(ev):
        cols = open(ev).readline().rstrip("\n").split("\t")
        k = cols.index("pitch_corr")
        vals = []
        for line in open(ev).read().splitlines()[1:]:
            f = line.split("\t")
            if len(f) > k and f[k] not in ("", "nan"):
                vals.append(float(f[k]))
        if vals:
            r["pitch_corr"] = float(np.mean(vals))
    if os.path.isdir(big):
        mine = metrics.summary(metrics.folder(big))
        real = metrics.summary(metrics.folder(REAL))
        ratio = lambda k: mine[k] / real[k] if k in mine and real.get(k) else None
        r["range_vs_real"] = ratio("range_st")
        r["final_fall_st"] = mine.get("fall_st")
        r["real_final_fall_st"] = real.get("fall_st")
        r["pauses_per_s_vs_real"] = ratio("pauses_per_s")
        r["pause_ms_vs_real"] = ratio("pause_ms")
        r["flux_vs_real"] = ratio("flux")
        if "hnr" in mine and "hnr" in real:
            r["hnr_excess_db"] = mine["hnr"] - real["hnr"]
        words = f"{big}/words.tsv"
        if os.path.exists(words):
            rough = sum(int(l.split("\t")[3]) for l in open(words).read().splitlines()[1:] if l.count("\t") >= 3)
            r["rough_joins_per_s"] = rough / seconds(big)
    q = f"build/sweep/{tag}-questions"
    if os.path.isdir(q):
        per = metrics.folder(q)
        names = sorted(per)
        yes = [per[n].get("rise_st") for n in names[:metrics_yesno()]]
        wh = [per[n].get("fall_st") for n in names[metrics_yesno():]]
        yes = [t for t in yes if t is not None]
        wh = [t for t in wh if t is not None]
        if yes:
            r["yesno_rise"] = float(np.mean([t >= metrics.RISE_SEMITONES for t in yes]))
        if wh:
            r["wh_fall"] = float(np.mean([t <= -metrics.RISE_SEMITONES for t in wh]))
    # The larger question sets (eval/yesno.txt, eval/wh.txt): one question
    # moves these by 0.033 rather than 0.14.
    for name, column, key, sign in (("yesno", "yesno30_rise", "rise_st", 1), ("wh", "wh30_fall", "fall_st", -1)):
        d = f"build/sweep/{tag}-{name}"
        if os.path.isdir(d):
            vals = [v.get(key) for v in metrics.folder(d).values()]
            vals = [v for v in vals if v is not None]
            if vals:
                r[column] = float(np.mean([sign * v >= metrics.RISE_SEMITONES for v in vals]))
    return r


def metrics_yesno():
    """Leading yes/no questions in eval/questions.txt: up to the first wh-word."""
    wh = ("where", "what", "why", "how", "who", "which", "when")
    lines = open("eval/questions.txt").read().splitlines()
    for i, line in enumerate(lines):
        if line.lower().startswith(wh):
            return i
    return len(lines)


def migrate():
    """Rewrite history under the current columns when they have grown,
    carrying old values across by column name."""
    if not os.path.exists(HISTORY):
        return
    lines = open(HISTORY).read().splitlines()
    old = lines[0].split("\t")
    if old == COLUMNS:
        return
    out = ["\t".join(COLUMNS)]
    for line in lines[1:]:
        values = dict(zip(old, line.split("\t")))
        out.append("\t".join(values.get(c, "") for c in COLUMNS))
    open(HISTORY, "w").write("\n".join(out) + "\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tag")
    ap.add_argument("--config", default="")
    ap.add_argument("--note", default="")
    ap.add_argument("--print-only", action="store_true")
    a = ap.parse_args()
    r = row(a.tag, a.config, a.note)
    line = "\t".join(fmt(r.get(c)) for c in COLUMNS)
    if a.print_only:
        for c in COLUMNS:
            print(f"{c}\t{fmt(r.get(c))}")
        return
    migrate()
    new = not os.path.exists(HISTORY)
    with open(HISTORY, "a") as f:
        if new:
            f.write("\t".join(COLUMNS) + "\n")
        f.write(line + "\n")
    for c in COLUMNS:
        if c not in ("config", "note", "date", "commit"):
            print(f"{c}\t{fmt(r.get(c))}")


if __name__ == "__main__":
    main()
