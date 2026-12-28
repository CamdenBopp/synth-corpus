# Checking unit timing on LJSpeech

This local diagnostic borrows the two 20 ms metrics from
[FA-Bench](https://github.com/olewave/fa-bench). It uses the project's existing
LJSpeech 1.1 recordings. It does not use FA-Bench datasets or code, and these
scores cannot be compared with its leaderboard.

The assistant estimated landmarks from listening and spectrograms, using
the synthesizer's pronunciation labels as a starting point. The text files
give phone onsets in milliseconds and one final offset. These are approximate
and share pronunciation assumptions with the system. In particular, assigning
one instant to a gradual transition or a stop closure is subjective. A 10 ms
difference can be smaller than the annotation uncertainty.

The pilot and check sets each contain eight short utterances outside the
Swift model's training stride. The one-hop experiment was chosen on the
pilot before viewing the check predictions. Use fresh recordings for further
tuning or independent evaluation. The later vowel experiment is exploratory.

## Reproduce

Run from the repository root with Python 3.9 or newer. Only the optional
acoustic cross-check requires NumPy. Use a fresh scratch directory. The
complete rebuild needs about 4 GB of storage.

```sh
python3 -m unittest discover -s eval/alignment
work=$(mktemp -d)
e=eval/alignment
src=build/align/alignments.tsv
corpus=corpora/ljspeech/LJSpeech-1.1
bundle=build/voice-bundle
v=.build/release/voicebuild
python3 "$e/earlier.py" "$src" "$work/earlier.tsv"
for set in pilot check; do
    python3 "$e/score.py" "$e/$set.txt" "$src" --clips
    python3 "$e/score.py" "$e/$set.txt" "$work/earlier.tsv" --clips
done
python3 "$e/sibilants.py" "$corpus" "$src" "$work/earlier.tsv"
python3 "$e/vowels.py" "$bundle" "$work/vowels"
"$v" voice "$corpus" "$work/earlier.tsv" "$work/early"
"$v" word-keys "$work/early" "$work/earlier.tsv"
for file in breaks.plist cmudict-LICENSE cmudict.dict durations.plist intonation.plist lts.plist; do
    cp "$bundle/$file" "$work/early/"
done
for dir in "$bundle" "$work/vowels" "$work/early"; do
    "$v" batch "$dir" "$dir/cmudict.dict" "$dir/lts.plist" eval/sentences.txt "$work/$(basename "$dir")-audio" --set preset=6 --phones
done
```

The earlier variant moves internal state and phone boundaries one 221-sample
hop earlier, preserving endpoints and at least one frame per state. This
changes both unit cuts and join features. The narrower variant changes only
the boundary field in a copy of the v2 unit table, before vowels following
a consonant, with at least one hop left on each shifted consonant. It shares
the original files by symlink. Treat those files as read-only. Neither
experiment changes the synthesizer's defaults. Unit selection can still change
when duration costs change.

## Metrics

The scorer uses VoiceBuilder's half-hop convention. It strips stress digits,
keeps internal pauses and removes padding silence. A minimum-edit alignment
matches labels without looking at timing. Both word timestamps count separately.
An interior phone boundary requires adjacent matches on both sides. The two
outer edges require the matching edge phone. A gap or substitution costs hits.
Missing clips count against recall. Only IDs from the reference file are scored.

F1 is twice the number of hits within 20 ms divided by the sum of reference
and predicted counts. MAE and signed bias use all matched times, including
misses outside tolerance. Positive bias means late. Phone rows group by
incoming sound except at pauses and outer edges. The stop row includes
P, T, K, B, D and G.

| Eight check clips | Original F1 | Earlier F1 | Original MAE | Earlier MAE |
| --- | ---: | ---: | ---: | ---: |
| Word timestamps | 55.41% | 63.51% | 23.80 ms | 21.26 ms |
| Phone boundaries | 51.88% | 63.91% | 23.37 ms | 19.95 ms |
| Vowels | 54.55% | 72.73% | 24.11 ms | 15.71 ms |
| Stops | 33.33% | 44.44% | 27.99 ms | 23.88 ms |
| Other consonants | 61.90% | 71.43% | 18.44 ms | 17.55 ms |
| Pauses and edges | 50.00% | 55.00% | 26.66 ms | 30.22 ms |

On 546 additional recordings, sibilants.py finds the strongest directional
change in high-to-low spectral energy within 60 ms of the midpoint of the
two timing hypotheses. It requires two phones at least 70 ms long and a
15 dB change over 16 ms. The median absolute distance to this cue fell
from 15 to 7 ms on 725 sibilant-to-vowel transitions and grew from 7 to
13 ms on 1,068 vowel-to-sibilant transitions. The search is conditioned on
the original alignment and this cue may fall inside a phone. Use it as
a check on direction, not a reference transcription.

## Hybrid voice

Preset 7 chooses one table per synthesis request. The early table is the
starting point for fluent speech and yes/no questions. Minor breaks favor
the vowel-onset table. Adjacent vowels crossing from primary stress to
unstressed across words favor original timing. For an unexpectedly high
pitch in the last four phones of a falling ending, the selector also tries
original timing and keeps it if the excess is smaller. These are listening
heuristics. No sentence text or recording IDs are used to select a table.
One timing choice applies to the whole request, including multi-sentence text.

After running the commands above, assemble a separate voice. The two extra
tables must refer to the same samples, phones and source positions. The
original and early pools and word keys should compare byte for byte.
Run these commands in a shell with error checking enabled.

```sh
set -e
cmp "$bundle/pool.pcm" "$work/early/pool.pcm"
cmp "$bundle/wordkeys.bin" "$work/early/wordkeys.bin"
dest=build/voice-hybrid
mkdir "$dest"
for file in pool.pcm units.bin wordkeys.bin breaks.plist cmudict-LICENSE cmudict.dict durations.plist intonation.plist lts.plist; do
    cp "$bundle/$file" "$dest/"
done
cp "$work/early/units.bin" "$dest/early.bin"
cp "$work/vowels/units.bin" "$dest/onsets.bin"
"$v" batch "$dest" "$dest/cmudict.dict" "$dest/lts.plist" eval/sentences.txt "$work/hybrid" --set preset=7 --timing
```

For a single line, call voicebuild say with the same three input paths,
the quoted text, -o output.wav and --set preset=7. Switch to preset 6 on
the same bundle to compare original timing. The additional tables are
memory mapped. Loading computes a second set of selector statistics.
The speech extension's device memory and startup costs have not been measured.
