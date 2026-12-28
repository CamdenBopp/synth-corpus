"""Self-contained listening queue, plus the full machine-readable findings."""

from collections import Counter
from html import escape

import numpy as np
from scipy.io import wavfile

from pipeline import SR, read, save


def summary(records, samples):
    status = "CLEAR"
    metrics = {}
    blockers = []
    for stage in ("source", "normal", "fast"):
        rows = (
            list(records.values())
            if stage == "source"
            else [r for r in samples if r["stage"] == stage]
        )
        if not rows:
            continue
        issues = [t for r in rows for t in r["issues"]]
        counts = Counter(t["code"] for t in issues)
        stats = metrics[stage] = dict(
            count=len(rows),
            findings=counts,
            flagged=sum(bool(r["issues"]) for r in rows),
        )
        if stage == "source":
            stats["quarantined"] = sum(r["quarantined"] for r in rows)
            stats["eligible"] = len(rows) - stats["quarantined"]
            if not stats["eligible"]:
                blockers.append("No usable sources")
            if counts["unaligned"] or counts["length"]:
                blockers.append("Alignment coverage or duration mismatch")
        else:
            total = sum(r["words"] for r in rows)
            errors = sum(r["errors"] for r in rows)
            stats.update(
                words=total, edits=errors, wer=round(errors / max(1, total), 5)
            )
            if not total or stats["wer"] > (0.05 if stage == "normal" else 0.09):
                blockers.append(
                    f"{stage} recognition above word error budget or no words"
                )
            if counts["vowel_leak"]:
                blockers.append(f"{stage} has a possible extra vowel before a stop")
            if any(t["priority"] >= 100 for t in issues):
                blockers.append(f"{stage} has unusable audio")
        if issues:
            status = "REVIEW"
    return dict(
        status="HOLD" if blockers else status, blockers=blockers, metrics=metrics
    )


def queue(records, samples):
    # Round robin by issue family. Frequent ASR disagreements cannot crowd
    # rarer splice artifacts out of the first listening pass.
    groups = {}
    for r in samples + list(records.values()):
        if not r["issues"] or "seconds" not in r:
            continue
        for t in r["issues"]:
            groups.setdefault((r["stage"], t["code"]), []).append((r, t))
    seen = set()
    for rows in groups.values():
        rows.sort(key=lambda rt: -rt[1]["priority"])
    while groups:
        order = sorted(groups, key=lambda k: -groups[k][0][1]["priority"])
        for k in order:
            rows = groups[k]
            while rows:
                r, t = rows.pop(0)
                if r["path"] not in seen:
                    seen.add(r["path"])
                    yield r, t
                    break
            if not rows:
                del groups[k]


def report(out, records, samples):
    data = summary(records, samples)
    chunks = [
        """<!doctype html><html lang="en"><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Voice quality review</title>
    <style>body{max-width:46rem;margin:auto;padding:1rem;font:1.15rem/1.55 system-ui}
    audio{width:100%}section{border-top:1px solid;padding:1rem 0}
    a:focus, audio:focus{outline:4px solid #2168bb}</style>
    <main><h1>Voice quality review</h1>"""
    ]

    def say(text):
        print(text)
        chunks.append("<p>" + escape(text) + "</p>")

    say("Decision — " + data["status"] + ". No voice was installed.")
    for msg in data["blockers"]:
        say(msg)
    for stage, s in data["metrics"].items():
        if stage == "source":
            say(
                f"{s['count']} source clips. {s['quarantined']} quarantined by checks. "
                f"{s['flagged']} with findings including text differences."
            )
        else:
            say(
                f"{stage.capitalize()} speed. {s['edits']} word edits over {s['words']} words "
                f"({100*s['wer']:.1f}%). {s['flagged']} of {s['count']} renders flagged."
            )
    chunks.append("""<p>Headings jump between examples. Source clips are original recordings.
    Normal and fast clips are synthesized. Speech recognition can mishear words.
    Pitch and reflection flags are listening suggestions. Times refer to the full file.
    Excerpts preserve the original gain.</p>""")
    folder = out / "listen"
    folder.mkdir()
    index = []
    normal = {r["id"]: r for r in samples if r["stage"] == "normal"}
    for n, (r, t) in enumerate(queue(records, samples), 1):
        if n > 24:
            break
        label = f"{n}. {r['stage']} {r['id']}. {t['code'].replace('_',' ')}"
        chunks.append("<section><h2>" + escape(label) + "</h2>")

        def player(title, path, time, suffix):
            x = read(path)
            total = len(x)
            a, b = 0, total
            if time is not None and len(x) > 4 * SR:
                a = max(0, round((time - 1.5) * SR))
                b = min(b, round((time + 1.8) * SR))
                x = x[a:b].copy()
                if a:
                    x[:110] *= np.linspace(0, 1, 110)
                if b < total:
                    x[-110:] *= np.linspace(1, 0, 110)
            name = f"listen/{n:02}{suffix}.wav"
            wavfile.write(
                out / name,
                SR,
                np.clip(np.round(x * 32768), -32768, 32767).astype("<i2"),
            )
            chunks.append(
                f"<p>{escape(title)}. Excerpt starts at {a/SR:.2f} seconds.</p>"
                f'<audio controls preload="none" aria-label="{escape(title)}" src="{name}"></audio> '
                f'<a href="{name}">Open {escape(title)} as WAV</a>'
            )
            return name

        reason = t["reason"]
        if t["time"] is not None:
            reason += f" at {t['time']:.2f} seconds"
        chunks.append(f"<p>{escape(reason)}</p><p>{escape(r['text'])}</p>")
        if "heard" in r and r.get("errors"):
            chunks.append("<p>Recognizer heard “" + escape(r["heard"]) + "”</p>")
        audio = player(label, r["path"], t["time"], "")
        index.append(dict(label=label, reason=reason, file=audio))
        if r["stage"] == "fast":
            player(
                "Same sentence at normal speed",
                normal[r["id"]]["path"],
                None,
                "-normal",
            )
        visited = set()
        for j, unit in enumerate(t.get("units", [])):
            key = unit["id"]
            if key not in records or key in visited or "seconds" not in records[key]:
                continue
            visited.add(key)
            original = records[key]
            player(
                f"Source {key}, {unit['word']} to {unit['next_word']} at {unit['start']:.2f} seconds",
                original["path"],
                unit["start"],
                f"-source{j+1}",
            )
        chunks.append("</section>")
    save(out / "listen.json", index)
    chunks.append("</main></html>")
    (out / "review.html").write_text("\n".join(chunks))
    save(out / "summary.json", data)
    return data["status"]
