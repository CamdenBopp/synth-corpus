# Cadence voice profile

Preset 13 is an opt-in extension of Flow. The Swift API is
`useCadenceSettings(rate:)`. Set the playback rate before synthesis and pass
the same rate to `audio(_:atRate:)`. The batch command does this automatically.
For example, from the project root, with the voice directory in V, run

    swift build -c release --product voicebuild
    .build/release/voicebuild batch "$V" "$V/cmudict.dict" "$V/lts.plist" prompts.txt out --set preset=13 --rate 1.6

The optional selection.bin file is specific to an ordered version 2 voice
at 22,050 Hz. Rebuild it after changing the pool, unit cuts, corpus order,
alignment or source gain. A missing profile disables both learned costs.
An inconsistent header, length, unit order check or nonfinite coefficient
fails loading. The order check is a guard against mix-ups, not an integrity
check of the entire pool.

## Building the profile

Use an aligned LJSpeech-style input directory, the alignment table that
produced the voice, and the same acoustic model used to align it. The
following assumes the project root, the local ingest Python environment
with NumPy, a release build, an unused work directory in WORK, the voice
in V, the input directory in CORPUS and alignment table in ALIGN.

    awk -F '\t' '!/^#/ && !seen[$1]++ { print $1 }' "$ALIGN" > "$WORK/ids.txt"
    .build/release/voicebuild gop build/align/acoustic-model.plist "$WORK/gop.tsv" --real "$CORPUS" "$ALIGN" "$WORK/ids.txt"
    python3 tools/ingest/selection.py "$V" "$WORK/ids.txt" "$WORK/gop.tsv.phones"

The builder verifies phonemes at source positions, computes a low-tail
pronunciation penalty separately for each phone, and combines it with
unusually strong high-frequency bursts and large voiced pitch steps.
It measures retained audio on both sides of each potential cut. Logistic
regression distinguishes natural cuts from cuts between different
recordings of the same phone. A deterministic tenth of the clips is
reserved before shuffling. The logistic score is a proxy for unnatural
joins. Selection caps the penalty and exempts intact transitions.

At normal speed the selector makes intact words and adjacent word pairs
available during search, including candidates that the initial beam could
otherwise drop. Starting at 1.4 times the default rate, Cadence uses the
fitted seam cost instead. Both apply adaptive consonant gain. The threshold
interpolates between tests at 1 and 1.6 times speed. Do not assume an
improvement at other rates without testing. The package uses fixed tables
at runtime. Fitting is offline.

For controlled tests, place overrides after preset 13. The switches are
`unitQuality` (1.5), `adaptiveConsonants` (1), `recordedRun` (0.48 at
normal speed), `learnedJoin` (0.65 at fast speed) and `groupedProsody` (0).
Zero disables each term. The last switch tests sentence and phrase
register, word emphasis and stricter mid-phrase breaks. It retains the
existing duration model and yes/no ending rule. The old Mystery baseline
is `--set preset=12 --set spectralTarget=1.45`.

## Comparing word starts

Cadence checks the next sound in the source when choosing an initial
S or SH. When a splice would play part of the wrong vowel, it can switch
recordings within the hiss. It also penalizes unusually long L and R
onsets between vowels. To reproduce the previous Cadence settings, use
the following options together in this order.

    --set preset=13 --set onsetContext=0 --set protectFricativeOnsets=0 --set liquidTiming=0

The current defaults are 3, 1 and 28 respectively. Use the
[onset verifier](README.md#verify-word-starts-after-a-change) with the
matching alignment file to compare recordings and settings.
