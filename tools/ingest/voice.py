#!/usr/bin/env python3
"""Run from any directory. Never modifies a supplied corpus or voice."""

import argparse
import sys
from pathlib import Path

from chapters import segment
from pipeline import alignments, build_voice, prepare, render, save, stage, words
from report import report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    src = parser.add_mutually_exclusive_group(required=True)
    src.add_argument("--corpus", type=Path, help="metadata.csv and wavs/ directory")
    src.add_argument(
        "--chapters", type=Path, help="one text and audio file per chapter, same stem"
    )
    parser.add_argument("--out", type=Path, required=True, help="new run directory")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--scan", action="store_true", help="stop before alignment")
    mode.add_argument(
        "--audit", type=Path, help="test an existing bundle from this corpus"
    )
    parser.add_argument(
        "--alignments", type=Path, help="original alignments.tsv for --audit"
    )
    parser.add_argument(
        "--model", type=Path, help="optional existing acoustic model to speed alignment"
    )
    parser.add_argument("--exclude", type=Path, help="one rejected source ID per line")
    parser.add_argument(
        "--probes", type=Path, default=Path(__file__).with_name("probes.txt")
    )
    parser.add_argument(
        "--set",
        dest="settings",
        action="append",
        default=[],
        help="repeatable voicebuild override, preset=4 by default",
    )
    args = parser.parse_args()
    if (
        bool(args.audit) != bool(args.alignments)
        or args.audit
        and (args.chapters or args.exclude)
    ):
        parser.error(
            "--audit requires --alignments and the original --corpus without exclusions"
        )
    if args.model and (args.scan or args.audit):
        parser.error("--model is only used when building a new voice")
    prompts = [t.strip() for t in args.probes.read_text().splitlines() if t.strip()]
    if not prompts or any(not words(t) for t in prompts):
        parser.error("probes must contain spoken English text")
    if not any(s.startswith("preset=") for s in args.settings):
        args.settings.insert(0, "preset=4")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    save(
        out / "run.json",
        {
            k: str(v.resolve()) if isinstance(v, Path) else v
            for k, v in vars(args).items()
        },
    )
    (out / "probes.txt").write_text("".join(t + "\n" for t in prompts))
    prepare(out, not args.scan)
    corpus = (
        segment(out, args.chapters.resolve())
        if args.chapters
        else args.corpus.resolve()
    )
    exclude = set(args.exclude.read_text().split()) if args.exclude else set()
    records = stage(out, corpus, exclude)
    samples = []
    if not args.scan and any(not r["quarantined"] for r in records.values()):
        if args.audit:
            bundle, align = args.audit.resolve(), args.alignments.resolve()
        else:
            print("Building candidate voice.", flush=True)
            bundle, groups = build_voice(out, args.model, records)
        if args.audit:
            groups = alignments(align, records, True)
        save(out / "sources.json", list(records.values()))
        if bundle:
            samples = render(out, bundle, groups, args.settings, prompts, records)
        save(out / "samples.json", samples)
    status = report(out, records, samples)
    print("Listening queue:", out / "review.html")
    return {"CLEAR": 0, "REVIEW": 2, "HOLD": 3}[status]


if __name__ == "__main__":
    sys.exit(main())
