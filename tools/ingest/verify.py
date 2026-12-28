"""Check word onsets in an existing voice without rebuilding or running ASR."""

import argparse
from pathlib import Path

from acoustics import SR, onsets, read
from pipeline import (
    BUILDER,
    alignments,
    flagger,
    item,
    render_batch,
    render_trace,
    save,
    words,
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--voice", type=Path, required=True)
    parser.add_argument("--alignments", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--builder", type=Path, default=BUILDER)
    parser.add_argument(
        "--probes", type=Path, default=Path(__file__).with_name("probes.txt")
    )
    parser.add_argument(
        "--set",
        dest="settings",
        action="append",
        help="repeatable voicebuild override, defaults to preset=13",
    )
    args = parser.parse_args()
    prompts = [s.strip() for s in args.probes.read_text().splitlines() if s.strip()]
    if not prompts or not all(map(words, prompts)):
        parser.error("probes must contain spoken English text")
    groups = alignments(args.alignments, {}, True)
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    (out / "probes.txt").write_text("\n".join(prompts) + "\n")
    settings = args.settings or []
    if not any(s.startswith("preset=") for s in settings):
        settings.insert(0, "preset=13")
    paths, log = render_batch(
        out,
        args.voice.resolve(),
        settings,
        prompts,
        "1",
        "normal",
        args.builder.resolve(),
    )
    if "diagnostic " in log:
        raise ValueError("Selection diagnostic, see commands.log")
    findings = []
    for path, text in zip(paths, prompts):
        x = read(path)
        phones, links, joins = render_trace(path, groups)
        if len(x) < 882 or not x.any() or abs(phones[-1][3] * SR - len(x)) > 1:
            raise ValueError(f"Missing speech or inconsistent phone timing in {path}")
        r = item(path.stem, path, text, "normal")
        onsets(x, phones, links, joins, flagger(r))
        for issue in r["issues"]:
            print(f"{path.name} at {issue['time']:.3f} s. {issue['reason']}")
        if r["issues"]:
            findings.append(r)
    status = "REVIEW" if findings else "CLEAR"
    if any(i["code"] == "vowel_leak" for r in findings for i in r["issues"]):
        status = "HOLD"
    save(
        out / "onsets.json", dict(status=status, checked=len(paths), findings=findings)
    )
    print(f"{status} — onset findings in {len(findings)} of {len(paths)} renders.")
    return {"HOLD": 3, "REVIEW": 2, "CLEAR": 0}[status]


if __name__ == "__main__":
    raise SystemExit(main())
