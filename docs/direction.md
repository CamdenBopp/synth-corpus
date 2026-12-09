# Direction: deterministic unit selection, Alex-class

Decided 2026-12-07. Supersedes the report's "formant first" recommendation.

## Why unit selection leads

The research report ranked a formant engine first, on thin fast-rate evidence
(Trouvain's pilot). Alex is the counterexample that matters: a concatenative
voice that VoiceOver users run at very high rates every day. So the main voice
is unit selection, and fast-rate intelligibility becomes something we measure,
not something we assume a formant engine wins.

## Apple's method, minus the neural part

Apple's Siri voices from iOS 10 on use hybrid unit selection
(Interspeech 2017, "Siri On-Device Deep Learning-Guided Unit Selection
Text-To-Speech System"; Apple ML Journal, "Deep Learning for Siri's Voice").
A mixture density network predicts, for each target unit, distributions over
spectrum, pitch and duration, and over join quality. Those distributions become
the target and concatenation costs of an otherwise classical Viterbi unit search.

The deterministic version replaces the MDN with classical statistical models,
which are allowed here (HMM/GMM approved):

- HMM-guided unit selection: context-dependent HMMs trained on the corpus
  generate target spectral, F0 and duration trajectories, and the target cost is
  each candidate's distance from them (Ling & Wang, Interspeech 2006, "HMM-based
  unit selection using frame sized speech segments"; the DFKI hybrid MaryTTS work
  follows the same idea).
- Decision-tree (CART) clustering of contexts, as in HTS, gives the per-context
  Gaussians that stand in for the MDN's outputs.
- Joins: pitch-synchronous overlap-add at glottal closure instants, with the
  join cost measured on the same spectral features.

Every one of these is a fixed table at runtime. Synthesis is deterministic.

## Pipeline, in build order

1. Corpus IO and pitch tracking (YIN). Done: `SynthDSP`.
2. Glottal closure instants (zero-frequency resonator), for pitch marks.
3. Spectral features (MFCC / mel-cepstrum via vDSP).
4. Lexicon (CMUdict) and text normalisation for corpus transcripts.
5. Forced alignment: Montreal Forced Aligner as an external build tool first,
   pure-Swift GMM-HMM later.
6. Unit database: half-phone units with features, pitch marks, context.
7. Context-clustered HMM target models (CART + Gaussians).
8. Viterbi unit search with target and join costs; PSOLA joins.
9. Front end for arbitrary text; SSML; then the `ausp` system-voice extension.

## Corpus

The pipeline is corpus-agnostic. Development starts on LJSpeech (2.6 GB,
public domain, no attribution, normalized transcripts). Candidates for the
shipping voice, to compare once the pipeline runs end to end:

| Corpus | Hours | Rate | License | Notes |
|---|---|---|---|---|
| LJSpeech | 24 | 22.05 kHz | public domain | MP3-sourced, room noise, likeness unresolved |
| Hi-Fi TTS (OpenSLR 109) | 17.7 to 58 per speaker, 10 speakers | 44.1 kHz | CC BY 4.0 | also LibriVox MP3-sourced; 41 GB single archive |
| CMU ARCTIC | about 1 per speaker | 16 kHz | BSD-style | studio, phonetically balanced; too small for Alex-class |
| Own recording | 10 to 20+ | 48 kHz | ours | only route with studio quality and clean consent |

Alex-class quality needs many hours of clean, consistent studio speech. No
public corpus fully provides that, so a consenting recorded speaker is the
likely end state. LibriVox-derived sets are the proving ground.

## Measurements

### YIN on LJSpeech (2026-12-07)

200 clips (every 65th file, 1,331 s of audio), release build, one core:

- Speed: 18x to 27x real time, so the full 24-hour corpus takes roughly an
  hour per core before any optimisation.
- Median F0 per clip 190 to 245 Hz. The p95 of 340 to 360 Hz is real, not an
  octave error: at 0.07 s into LJ001-0001 the spectrum peaks at about 430 Hz
  with a harmonic near 860 Hz and almost nothing at 215 Hz (sox stat -freq).
- Defect: 2.25% of voiced frames sit on an octave-like jump (frame-to-frame
  ratio above 1.7 or below 0.59), and 0.52% are single-frame blips such as
  246 -> 82 -> 248 Hz. Likely cause, not yet confirmed: the global-minimum fallback picking a
  subharmonic lag. Unit selection matches on pitch, so these must be fixed
  (YIN step 6 or a pYIN-style Viterbi path over candidates) before building
  the unit database.

### Swift HMM aligner on LJSpeech (2026-12-07)

- Trained from a flat start on every 4th utterance (3,275 clips, 2.15 M frames),
  39-dim MFCC with per-utterance CMVN, 3-state phone HMMs, mixtures 1-2-4-8.
  Mean log-likelihood rose from -53.1 to -43.6 per frame over 13 passes.
- Aligned all 13,100 utterances, 0 failures, 106 s wall clock, 428 MB peak.
  2,275 of 224,879 words came from letter-to-sound.
- Independent check with Apple's on-device SpeechTranscriber (`tools/asr`):
  99 words cut out at the aligned word boundaries were recognised exactly 86% of
  the time; the same words cut 60 ms late, 53%. Misses are mostly homophones,
  rare names, or a neighbouring word picked up at the edge.
- Known defect: some phone-to-pause boundaries run late. In LJ001-0001 the
  energy falls at about 0.60 s but the pause is aligned from 0.672 s. Diphone
  cuts sit mid-phone, so this matters less for units than for pause lengths.

## Intelligibility tuning, 2026-12-07

Scored with eval/run.sh (Apple's on-device recognizer as listener). Test
set is 24 sentences / 231 words, held-out is 60 / 493. Weights are chosen
on held-out.

| Change | Test WER | Held-out WER |
|---|---|---|
| Baseline (diphone, stress, pause context only) | 6.9% | 5.9% |
| + phonetic-context target cost, weight 0.5 | 3.9% | 2.6% |
| + phonetic-context target cost, weight 1 (shipped) | 3.0% | 2.6% |
| + phonetic-context target cost, weight 2 | 2.6% | 3.4% |

Dead ends, do not retry as-is:

- **Phone-duration join cost.** Penalize a joined phone whose length
  strays from its corpus median (by phone and stress) beyond 0.35
  octaves. Without the context cost, at weights 0/0.5/1/1.5/2: held-out
  5.9/6.7/6.1/6.7/6.3%. On top of context weight 1, at weights 1/2:
  held-out 5.3/4.3% against 2.6% without it. It looked like a fix for
  "dog" heard as "door" (vowel 255 ms, G 30 ms) and scored 2.2% on the
  test set, but that was noise. A real duration model probably needs
  predicted targets (phrase position, syllable count), not corpus medians.
- **Clamping the join's period shift** to half the incoming unit's first
  half, so a 10 ms half can't be skipped. It made no difference (16 and
  29 errors, the same as baseline).

## Pitch contour target, 2026-12-07

Camden heard an emphatic upward inflection on "power" and "homes": the
units came from rising contexts (276 to 366 Hz, and up to 428 Hz). The
selector only compared pitch across joins, never against where pitch
should be in the phrase.

PitchContour learns the median F0 of the speaker's phones by phrase
position. It uses the last four phones one by one, five slices of the
rest of the phrase, the utterance-final phrase, and primary-stressed
vowels. Fitted on 90% of LJSpeech utterances and scored on the other
10%, its RMS error is 4.41 semitones against 4.68 for a flat line. At
the ends of final phrases it is 7.52 against 8.81. The learned shape
declines from 230 to 187 Hz through a phrase, and the last stressed vowel
of a sentence falls to 150 Hz.

Selection charges `pitch` (4.0 per octave) beyond a 4-semitone
tolerance at each voiced edge. Held-out, 60 sentences:

| Setting | Edges more than 6 st off contour | WER |
|---|---|---|
| pitch 0 (before) | 10.4% | 2.6% |
| pitch 1 | 1.0% | 2.8% |
| pitch 2 | 0.3% | 3.0% |
| pitch 4 (shipped) | 0.1% | 2.8% |
| pitch 8 | 0.1% | 2.4% |
| pitch 4, tolerance 2 | 0.1% | 3.9% |

WER differences of one or two words are noise; a 2-semitone tolerance
is too tight.

Dead end: an end-of-sentence "final rise" metric (pitch slope over the
last 400 ms of voicing). Natural LJSpeech statements score a 27% rise
rate because the tracker struggles with creaky voice and octave errors
at utterance ends. It cannot tell the voices apart.

About 10% of selected vowel edges have no detectable pitch, with or
without the pitch cost (10.3% vs 10.4%). That is YIN failing on creaky or
reduced vowels in the corpus. The pitch cost does not exploit it.

## Question intonation, 2026-12-07

LJSpeech has 40 clips ending in "?" out of 13,100, too few to learn a
rise. Yes/no questions now get a rule: over the last four phones, targets
of +1.5, +4, +8 and +12 semitones above the statement level four phones
from the end. Wh-questions ("where", "how", ...) keep the falling
contour. Measured with `voicebuild batch --endings` on
eval/questions.txt: median pitch of the units chosen for the last four
phones, relative to the sentence median.

| Setting | Yes/no ending | Yes/no rising >2 st | Wh ending |
|---|---|---|---|
| No rise (before) | about 0 (-6.4 to +8.2) | 2/15 | -0.9 |
| Rise to +6.4 st, tolerance 1 | +0.5 | 1/13 | -0.9 |
| + pitch-less voiced edges charged | +1.4 | 4/15 | -1.4 |
| Rise to +9 st, no shortfall tolerance | +3.6 | 10/15 | -1.4 |
| Rise to +12 st, no shortfall tolerance (shipped) | +5.7 | 12/15 | -0.9 |

Two findings:
- Units land well short of the targets, so the targets overshoot on
  purpose.
- Pitch-less edges were a real loophole at rising endings: every unit
  for a sentence-final "button" was creaky and pitch-less, so it paid no
  pitch cost. Charging a voiced sound with no pitch as a 4-semitone miss
  fixes this. At that level it changes nothing in statements; at 6 it
  reshuffled statements and cost 3 words on the test set.

WER after the change: test 2.6%, held-out 2.8%, questions 3.4%, the same
as before.

## Duration targets, 2026-12-07 (second attempt, works)

DurationModel learns each phone's median length by stress (unstressed,
primary, secondary; none for consonants) and by phrase-final syllable,
backing off to stress-only and then phone-only below 20 examples. Fit on
90% of utterances and scored on the other 10% (`voicebuild durations`),
its RMS log2 error is 0.638 against 0.660 for one median per phone. In
final syllables it is 0.811 against 0.934 for stressed vowels, and 0.646
against 0.769 for consonants. Learned lengthening: stressed AA 100 to
160 ms, IY 110 to 180 ms.

The cost applies to each unit half against half the expected length.
That makes it a target cost, so it also covers unbroken corpus runs and
preselection, unlike the failed join-only version. Weight 1 per octave
beyond 0.8 octaves. Errors, as test + held-out + questions out of 840
words:

| Setting | Errors |
|---|---|
| Off | 24 |
| Weight 1, tolerance 0.5 | 21+ |
| Weight 1, tolerance 0.8 (shipped) | 18 |
| Weight 1, tolerance 1.0 | 19 |
| Weight 0.5, tolerance 0.8 | 21 |
| Weight 2, tolerance 0.8 | 29 |

Unit halves more than twice or less than half their expected length:
22.4% to 6.9% (held-out). Question endings still rise (14/15, median
+5.1 st). Load time rises about 0.12 s.

## Text frontend: written forms and homographs

Ideas from HelgeSverre/speak (MIT): a normalizer that reads dates, times,
phone numbers, web addresses, units and initialisms, and a homograph table
resolved from neighbouring words. Written here from scratch; the homograph
variants are CMUdict's own (a test checks every one exists).

eval/written.txt is 25 sentences of that kind of text. eval/written.sh
scores it, passing the recognizer's transcripts through `voicebuild
normalize` because it writes "3:30 PM".

| Build | Hard-text WER | Test + held-out + questions errors (840 words) |
|---|---|---|
| Before | 21.0% (46/219) | 18 |
| After | 3.7% (8/219) | 17 |

Most of the remaining 8 are scoring artifacts: "330 PM" read back as a
cardinal, "$1,500,000", "to" for "two".

The recognizer is no judge of homographs. The old build said "they
L AY1 V" and "the old R AH0 K AO1 R D player" and still scored 0% on those
lines, because its language model repairs them. The unit tests carry that
guarantee instead.

Known gaps: "the U.S. Army" breaks the phrase after "U.S." (a capital after
the period is read as a new sentence); "12/25" without a year is read as a
fraction. The aligner also uses the phonemizer, so a fresh alignment would
now label homographs in the corpus by context too; the shipped voice was
aligned with first variants. The rewrite pass costs 0.84 ms per sentence.

## Dead end: no upward jumps at statement ends, 2026-12-07

Camden heard "yesterday", "25th" and "99" as odd. The unit dump showed the
final "-day" 2.4 semitones above an already rising target (the end bin of
final phrases is noisy: 349 examples, RMS spread 10 semitones). Tried:
capping each final-phrase end bin at the one before it, plus a tighter
tolerance (2 st, against 4) for units above target, either everywhere or
only over a phrase's last four phones. "-day" then fell from 177 to 144 Hz.

| Setting | Errors, test + held-out + questions + hard text (1,059 words) |
|---|---|
| Before | 25 |
| Final-end cap only | 25 (1 of 60 held-out files changed) |
| Above-tolerance 3 st everywhere | 28 |
| Above-tolerance 2 st everywhere | 31 |
| Cap + 2 st over the last four phones | 24 |

Camden heard no difference among before, the last row, and 3 st
everywhere: all three made "99", ".com" and "yesterday" sound robotic. So
pitch targets were not the cause. Reverted.

## Dead ends: join placement, crossfade length, phrase-final syllables, 2026-12-07

Camden still heard "99", ".com" and "yesterday" as robotic, "the decay is
abrupt" on the nines, "like DoubleTalk". Errors below are test + held-out +
questions + hard text, out of 1,059 words; before = 25.

- Extra join cost for cuts inside vowels (0.5, 1, 2): joins in vowels in
  the sample sentence fell from 22 to 1, but errors rose to 29, 47, 46.
  The cuts moved into consonants at word boundaries ("Pete's and watched"
  heard as "Pete Sunwatched", "blue dress" as "blued rest"). Vowel middles
  are where diphone joins belong.
- Voiced crossfade of 2, 3, 4 pitch periods instead of 1: 26, 28, 29.
- Target cost when a unit half's recorded place in or out of its phrase's
  final syllable differs from the target's (yes/no question endings exempt,
  or their rise fell from 14/15 to 11/15): 27 errors, the extra ones
  spellings ("window sill"). It removed a measured 13 to 15 dB drop within
  5 to 10 ms in the last "nine" (the first half of its AY came from a
  mid-phrase recording, the second from a fading phrase-final one), and the
  whole final "nine" came from one recording. Camden: still weird.

Remaining lead, not yet tested: the first "nine" of "nine nine" has an AY of
85 ms (40 + 45 ms halves), about half a normal stressed AY. The duration
cost's 0.8-octave tolerance lets a 0.57x vowel through free; a clipped
vowel is the DoubleTalk sound.

## Dead end: Flite's accent intonation, 2026-12-07

Ported Flite's ToBI accent and tone CARTs and the Black and Hunt F0
regression to Swift (branch `flite-intonation`). The port is exact: on the
72 eval sentences where Flite's lexicon and CMUdict agree on stress, it
matches Flite 2.2's own accents, tones and all 1,471 F0 targets.

It still loses. Recognition errors on 1,059 words went from 25 (contour) to
33, 28 and 44 at pitch tolerances 4, 3 and 2. By ear, Camden heard rises on
seemingly random words, like old Ivona voices. The trees learned from radio
news, where nearly every content word carries H*, and with LJ's units each
accent lands as an isolated bump instead of a phrase shape.

If accents come back, try only the nuclear (last) accent per phrase, or use
the accent labels as a target-cost feature instead of hard pitch targets.

## REAPER pitch for unit edges: measures better, scores worse, 2026-12-07

The Swift REAPER port (SynthDSP/EpochTracker) matches the C++ original
frame for frame, including on 3 files outside its test set. On LJSpeech
YIN disagrees with it on voicing in about 10% of frames and is off by more
than 20% in 4.5%. A voice built with REAPER edge F0 (`voicebuild voice
--pitch reaper`) had 4.8% of vowel edges unpitched against YIN's 10.9%.

Errors, test + held-out + questions + hard text out of 1,059 words, YIN
voice 25 (deterministic: re-runs give the same counts):

| Change | YIN voice | REAPER voice |
|---|---|---|
| None | 25 | 37 (40 Hz floor), 36 (100 Hz floor) |
| Pitch cost on sonorants only | 23 | 36 |
| Short-half duration tolerance 0.6 / 0.4 octave | 28 / 30 | 36 / 47 |

- At its 40 Hz default floor REAPER tracks LJ's sentence-final creak, and
  the learned final-syllable target fell from 173 Hz to 82 Hz. A 100 Hz
  floor restores it (162 Hz) without changing the error count.
- The errors reshuffle rather than pile up: REAPER fixes "park" and
  "pizza" and breaks "soaked" and "cheered". The selection weights were
  tuned against these sets on YIN measurements, which biases the score
  toward YIN.
- Question rises: 14/15 (YIN), 13/15 (REAPER), 11/15 (REAPER, 100 Hz).
- By ear (Camden): B's rise on "menu" was better but cut off. B chose a UW
  of 50 ms whose middle is unvoiced; A's is 160 ms at a measured 434 Hz,
  possibly a YIN octave error that the +12 st question overshoot was
  calibrated against. A tighter short-duration tolerance did not change
  that choice.
- "Peeetza": the IY of "pizza" is 180 ms (YIN) and 150 ms (REAPER) against
  a 110 ms median; the 0.8-octave duration tolerance lets both through.

YIN stays the default. Next: use REAPER's epochs for pitch-synchronous
pitch shifts, so a rise does not depend on finding a recorded unit at the
target pitch, then recalibrate the question rise on REAPER measurements.

## 2026-12-08: join artifacts, durations, and a recognition test with power

**Measuring joins.** `evaluate` now reports the spectral step across every
join (cepstral distance between frames 20 ms either side, c0 skipped) and
the same step mid-phone in the held-out real recordings. A join is rough
when its step exceeds the 95th percentile of natural steps for its phone.
Our non-join phone middles score 3.8 to 4.5% rough, so the metric is fair.
The old voice: 10.8% of 5,940 joins rough. S joins are the worst (171 of
400), then F and P.

**The recognition test was too small.** The four sets (1,059 words) can't
separate configs: on the 205 held-out LJ sentences synthesized with their
units removed (3,511 words, `evaluate --save`, scratch script `bigwer.sh`),
a paired bootstrap needs a difference of about 25 errors to be real. Real
recordings score 89 errors, the old voice 165. Judge on both sets together.

Dead ends (do not retry):
- Equal-power or longer unvoiced crossfades: S roughness unchanged (171 to
  170). The S mismatch is between tokens, not at the splice. The fade is
  also capped at `maximumPeriodSeconds` (15 ms).
- Obstruent join weight 2 to 4: moves joins into vowels (AH rough 42 to 68).
- Join cost on frames 20 ms either side of the cut (`joinContext`): rough
  joins 643 to 382 at weight 2, but recognition errors on the small set 25
  to 29 (weight 2) and 52 (weight 4): "light rain" heard as "light train",
  "blue dress" as "blued rest". Averaged with the cut distance: 41 and 41.
  Frames kept inside the phone: 45. On the big set, 166 against 165:
  neutral there. It picks smooth, average-sounding tokens.
- Per-phone scaled join distance (`phoneScaledJoin`): 18% fewer rough
  joins, but 184 errors against 165 on the big set (CI -3 to +43) and 209
  against 191 on both sets combined.
- A penalty for pitch inside voiceless consonants (`voicedVoiceless`): the
  282 Hz "S" in "pizza" was measured on the output, not the unit; no change.

**Duration predictor** (`voicebuild duration-fit`, `durations.plist`): a
regression tree over 18 context features predicts held-out LJ phone
lengths with 0.501 octaves RMS error against 0.641 for per-phone medians.
Used for the selection's duration target (`durationModel=1`) at the
default 0.8-octave tolerance: word timing 0.347 to 0.305 RMS log2 against
the speaker, MFCC distance 39.17 to 38.69, pitch correlation 0.325 to
0.347. Clarity: 191 errors combined, the same as the old voice. Tighter
tolerances (0.5, 0.3) were worse on every measure. "Pizza" drops from 5
joins to 3.

**Pitch correction does not cost clarity** on the big set: correction
everywhere toward the intonation model 167 errors, the same with the
duration correction off ("hybrid 1") 161, old 165.

**Join pitch smoothing** (`smoothJoins=1`) spreads each join's pitch step
beyond 0.5 semitones over 40 ms either side. On top of the duration model
and model pitch, combined errors fell from 195 to 185, and the mean pitch
step at joins from 1.63 to 1.14 semitones. Natural speech is 1.36.

**Fricative boundary joins** (`fricativeBoundaryJoins=1`, after AT&T's
half-phone joins): when two consecutive units would join inside S, SH, F
or TH, the join moves to the fricative's edge with a 5 ms fade. Combined
errors 173 (147 + 26) against 185, rough joins 518 (9.4%). This is the
best configuration measured so far:
`durationModel modify modPitchEverywhere intonation modPitchTolerance=0.5
modDurationTolerance=9 smoothJoins fricativeBoundaryJoins=1`.

More dead ends (do not retry):
- Boundary joins in stops and HH (`fricativeBoundaryJoins=2`, `3`): T
  rough joins 23 to 77. The burst is the stop; cutting at its edge splits
  the closure from the release. Voiced fricatives were no better.
- Optimal coupling (Conkie and Isard; `coupling`, a search of up to
  20 ms either side for the closest pair of frames): rough joins 518 to
  506 to 511. Negligible. The mismatch is between tokens, not timing.
- Recording drift across LJ chapters: per-chapter spectral offsets reach
  0.35 standard deviations, but rough joins do not grow with the chapter
  distance between the units. Not the cause.

**Phrase breaks** (`voicebuild break-fit`, `breaks.plist`,
`phraseBreaks=1`): a regression tree after Taylor and Black (1998) over
word position, syllable counts and word class predicts where LJ pauses
150 ms or more between words that punctuation does not separate. 4.3% of
such junctures are breaks; the median pause is 321 ms. Held-out: 123
breaks, 140 predicted, precision 0.32, recall 0.37, F1 0.34. Readers'
choices vary, so a low F1 is expected here. A predicted break ends a
minor phrase (250 ms pause, phrase-final lengthening). On top of the best
configuration: combined errors 177 against 173 (noise), pitch
correlation 0.444 to 0.426. Recognition cannot judge phrasing; left
opt-in for a listening test.

**Error analysis against the real recordings** (words the recognizer gets
right on LJ's audio and wrong on ours, 79 on the big set) showed two
patterns:

- "The" before a vowel: always DH AH0, so "the approximate" ran two
  schwas together and was heard as "proximate" (also "apparent",
  "accumulation", "inorganic", "axis", "the eleventh"). Readers say DH IY0
  there; Festival and Flite apply the same post-lexical rule.
  `theBeforeVowel=1`: big set 145 to 135 errors, combined 170 to 158;
  paired bootstrap difference -10, 95% CI [-18, -3]. A real win.
- Final words dropped ("end quote", "started up"). 196 of 205 outputs
  ended with under 100 ms of near-silence (median 70 ms), because the last
  unit ends where LJ's trimmed clip ends. Real recordings: 2 of 205.
  `padSilence=1` fades the last 10 ms and appends the 300 ms trailing
  pause. Negative result for clarity: 173 to 170 combined, and the old
  voice 165 to 166. "End quote" is still dropped. Kept as opt-in because
  it is what `trailingPause` promised, not because it helps recognition.

**Morphological fallback** (`morphology=1`, `voicebuild morph-eval`):
before letter-to-sound, a known stem plus an English suffix (-s, -es, -ed,
-ing, -er, -ness, -less, -ly, -ment, -ful, longest first, with silent-e
and undoubled stems). On 1454 held-out CMUdict words it can build, 87.0%
exact against 68.0% for letter-to-sound; 2.7 against 5.9 phone errors
per 100. On the recognition test, no change (135 = 135): the words it
covers there, letter-to-sound already got right, and the ones it got
wrong ("vended", "adduced") have stems CMUdict lacks.
Dead end: compounds (two known words, "coldbath"). With them on, 54.0%
exact against 57.0%, 12.9 against 8.9 phone errors: "acetone" as ace +
tone, "saward" as saw + ard. Off by default (`compounds`).

"Esq." now expands to "esquire" (recognized correctly afterwards).

**Join weight re-sweep** on the current stack (best configuration plus
`padSilence` and `theBeforeVowel`), combined errors: 0.3 150, 0.5 167,
0.7 154, 1.0 158, 1.5 171, 2.0 181. Between 0.3 and 1.0 the paired
bootstrap intervals span about ±18: noise. Keep 1.0.

**Rough joins do not cost recognition.** `evaluate --save` now writes
`words.tsv` (joins and rough joins inside each word). At join weight 1,
words with a rough join are misrecognized 3.0% of the time, words with
no join 3.0%, words with only smooth joins 3.1%. Join roughness is a
sound-quality problem for the ear, not an intelligibility one, so the
recognition test cannot rank join work; listening has to.

More dead ends (2026-12-08, do not retry):
- LPC spectral smoothing across joins (`spectralSmoothing`, Chappell and
  Hansen 2002: each frame's own residual through an envelope moving in
  log-area ratios from one side of the join to the other). Half-width
  15 ms: rough joins 9.3% to 8.8%, but big-set errors 135 to 146. 30 ms:
  rough joins 5.9%, near natural, but errors 205 and MFCC 38.7 to 39.8.
  It blurs consonants. The spectral-step metric rewards it; the ear and
  the recognizer do not.
- Shape-only pitch correction (removing the utterance's median pitch miss
  first): over 12 held-out sentences the mean shift is only +0.2
  semitones, so there is no register offset to remove. Mean absolute
  shift 1.48 to 1.40. Reverted.

**Camden, 2026-12-08:** likes the breathing pauses (`phraseBreaks`,
approved); hears older versions as clearer and less metallic; next
priorities are intonation, clarity and fluency.

**PSOLA load and the metallic sound.** PSOLA is transparent at zero shift
(-151 dB difference), so the buzz comes from shifting. Selection ignores
pitch misses under `pitchTolerance` (4 semitones) and aims at the binned
contour, while correction aims at the intonation model, so correction
moves 16.2% of phones by 3 semitones or more (mean 1.48). Over 12
held-out sentences, with breathing pauses on:

| selection | mean shift | 3+ st | big | small | pitch corr |
|---|---|---|---|---|---|
| binned, 4 st (current) | 1.48 | 16.2% | 134 | 25 | 0.407 |
| model, 2 st | 0.90 | 4.1% | 124 | 37 | 0.426 |
| model, 1 st | 0.67 | 3.8% | 138 | 33 | 0.438 |
| binned, 2 st | 0.97 | 5.7% | 144 | 25 | 0.429 |
| binned, 2 st, shifts capped at 3 st | | 0% | 138 | 30 | 0.434 |

Big-set differences are inside the paired bootstrap noise (about ±20).
Model-aimed selection costs the small set again (as before: 30 against
19). Choose between the 2-semitone rows by ear.

**Flat intonation.** The regression tree predicts each vowel's average
pitch, so its contour moves half as far as the speaker's (held-out
spread ratio 0.51, interquartile 0.43 to 0.61). With correction toward
it, the voice is flatter than the old one: per-word pitch spread 0.50 of
the real speaker's, old voice 0.66. `intonationSpread` expands the
contour around its mean (global-variance compensation in its simplest
form, after Toda and Tokuda 2007). On configuration E: 1.5x spread 0.63,
2x 0.76; pitch correlation unchanged (0.434); recognition 168, 173, 173
(noise).
New tree features (accents before and after, givenness, neighbouring
stress) barely move the held-out fit: RMS 4.07 to 4.06 semitones,
correlation 0.493 to 0.496. Kept; the voice still loads the older model.

**Fluency, measured** (205 held-out sentences, silences of 80 ms or more
inside the speech, 40 dB under the peak):

| | pauses per sentence | median (25th-75th) | pause share | length |
|---|---|---|---|---|
| real LJ | 1.98 | 240 ms (110-350) | 7.7% | 6.46 s |
| old voice | 1.23 | 230 ms (140-300) | 4.8% | 5.98 s |
| E with breaks | 1.81 | 250 ms (160-300) | 7.1% | 6.17 s |

Pitch jumps over 7 semitones per voiced second: real 1.11, old 1.02,
E 1.19. With breathing pauses, pause count, length and tempo are within
a few percent of the speaker, so what still sounds disfluent is in the
segments (joins, timbre), not the timing.

**Recognition errors by word-final phone** (real / old / E with 2x
spread): D 2.1 / 3.1 / 3.1%, T 3.0 / 3.7 / 3.2%, N 1.4 / 4.3 / 2.7%,
S 0.6 / 4.7 / 4.1%, R 2.4 / 4.7 / 7.1%, Z 2.7 / 2.7 / 3.6%. No ending
accounts for more than about six excess words; the remaining clarity gap
is spread thin, so there is no single segmental fix left to find with
the recognizer. The suspected final-D devoicing ("led" heard as "let")
is one point above real speech.

**Metallic timbre, research leads (2026-12-08).** Acero (ICSLP 1998)
attributes "metallic" PSOLA vowels to reused pitch periods stamping the
aperiodic high band periodically; Stylianou's HNM (IEEE Trans. SAP 2001)
avoids it by modifying only the harmonic band. Checked:
- Polarity (Legat et al. 2007): all 328 sampled LJ files have positive
  LPC-residual skew (median +1.08). Consistent; not the cause.
- `interpolateGrains`: each output period blends the two recorded
  periods around its source time instead of repeating the nearest.
  Transparent at zero shift (-151 dB). On F: recognition 148 + 29
  against 145 + 28 (noise), pitch correlation 0.438, MFCC distance 39.08
  to 39.42 (slightly duller). Opt-in, for the ear to judge.
Not yet tried: an HNM-style split that leaves the band above about
4 kHz unshifted (noise regenerated with a pitch-synchronous envelope).
- `unshiftedAboveHz=4000` (complementary 101-tap Blackman split; only
  the low band is pitch-shifted): transparent at zero shift (-149 dB);
  on F, recognition 153 + 29 (noise), MFCC 39.07. Clip H, unjudged.

**Camden's verdict on clips A to F (2026-12-08):** A, the old voice with
no pitch modification, has substantially better clarity but worse
intonation. Every pitch-modified version (B to F) has an unstable
"envelope" inside words. D had better intonation on "door" but odd
pauses and breaks; C had artifacts on "library" and "schedule". A
frame-energy wobble measure (mean second difference of 5 ms log energy
in loud stretches) does not separate them (real 1.01 dB, old 0.99,
B 0.93, F 1.03, G 1.00), so it is not what he hears.
Direction: get intonation from unit selection, not signal modification.

## Intonation from selection, no PSOLA (2026-12-08)

Base "I": old voice plus durationModel, fricativeBoundaryJoins, padSilence,
theBeforeVowel, phraseBreaks; modify off. Combined errors (big + small set),
pitch correlation with the held-out recordings, per-word spread ratio:

| config | errors | pitch corr | spread |
|---|---|---|---|
| A old voice | 165+26 = 191 | | |
| I | 154+26 = 180 | 0.324 | 0.70 |
| J = I + intonation, selectModelPitch | 151+33 = 184 | 0.335 | 0.75 |
| K = J + intonationSpread 2 | 154+37 = 191 | 0.385 | 0.91 |
| PSOLA config (hb) for comparison | 153+29 = 182 | 0.439 | 0.75 |

All within recognition noise. Aiming selection at the expanded contour buys
real pitch range (0.91, near natural) without signal modification, but
correlation stays below the PSOLA stack. Clips I, J, K sent for an ear verdict.

Sweep on K (errors big+small, pitch corr, spread, joins):

| K plus | errors | corr | spread | joins |
|---|---|---|---|---|
| pitch weight 8 | 169+32 = 201 | 0.392 | 0.91 | 5980 |
| pitchTolerance 2 ("kt2") | 142+28 = 170 | 0.418 | 0.94 | 6702 |
| beam 120 | 164+28 = 192 | 0.378 | 0.91 | 5734 |
| pitchTolerance 1 | 167+34 = 201 | 0.423 | 0.94 | 7239 |
| kt2, typicality pitch share 0 | 158+29 = 187 | 0.420 | 0.96 | 6692 |
| kt2, typicality pitch share 0.5 | 151+27 = 178 | 0.417 | 0.96 | 6694 |

kt2 is the best selection-only config: within noise of the PSOLA stack on
pitch correlation (0.44) with fewer errors. Dead end: the median-F0 term in
preselection typicality is not what flattens intonation; zeroing it moves
correlation by 0.002. The split-weight code was reverted.

DECtalk Paul on the same 205 sentences: 509/3511 (14.5%). Real recordings 89.
The recognizer is trained on natural speech, so this is a reference row, not
a clarity ranking. DECtalk is benchmark only: never a training source.

## Scorecard (2026-12-08)

`eval/scorecard.sh TAG [--set ...]` renders both test sets, transcribes them,
and appends a row to `eval/history.tsv`; `eval/scorecard.py TAG` re-scores a
run already on disk. Signal metrics live in `eval/metrics.py` (tests:
`python3 -I eval/test_metrics.py`). Columns:

- Clarity: errors on the 205 held-out sentences and on the small sets.
- Intonation: pitch correlation; pitch range (10th to 90th percentile,
  semitones) over real; statement-final fall; share of yes/no questions that
  rise 2+ st and wh-questions that fall 2+ st.
- Fluency: rough joins per second; pauses per second and pause length over real.
- Metallic: harmonicity (Boersma autocorrelation HNR) minus real, dB.

Validation against Camden's ear: every PSOLA-modified run (hb, bt2, bt2m3,
gv2, ig, sm15) is 0.50 to 1.16 dB more harmonic than the real recordings;
every unmodified run (old, ap, api, api2, kp8, kb120, kt1, kt2) is 0.08 to
0.47 dB less. That is the "metallic" split he heard between A and B to F.
Spectral flux did not separate them (all within 3% of real).

Questions: DECtalk Paul 0.93 yes/no rise, 0.86 wh fall; kt2 0.80 and 0.86;
the PSOLA stack hb 0.60 and 0.29. kt2 overshoots the statement-final fall
(-6.5 st vs real -3.7).

Tracker notes: plain argmax autocorrelation picked a multiple of the period
on clean voicing (395 Hz read as 79 Hz); fixed by taking the shortest lag
within 0.03 of the best peak. An upward octave gate stops final fricatives
reading as 300 to 400 Hz (DECtalk statements: rise 26 st, fall 0 without
it). A local-median jump filter changed real-speech numbers but no oracle
said which reading was right, and no synthetic test could exercise it:
dropped.

Spread sweep on kt2 (pitchTolerance 2): spread 1.5 gave 189 errors, range
0.81, fall -5.1, wh fall 0.29; spread 1 gave 174, range 0.67, fall -2.3,
wh fall 0.86. Neither beats spread 2 (170, range 0.96). Caveats: the wh rate
rests on 7 questions (one question = 0.14), and HNR moves with selection
alone (kt2 -0.08, spread 1.5 +0.09, spread 1 +0.26 dB with no PSOLA), so
treat HNR excess under about +0.3 dB as noise; the PSOLA runs start at +0.50.

Larger question sets (eval/yesno.txt, eval/wh.txt, 30 each, rendered but not
transcribed). Share rising 2+ st / falling 2+ st, with medians:

| version | yes/no rise | wh fall |
|---|---|---|
| old voice (A) | 0.80 (+7.8 st) | 0.60 (-3.9 st) |
| PSOLA stack hb | 0.77 (+6.3) | 0.57 (-2.5) |
| L (kt2) | 0.70 (+6.8) | 0.50 (-2.0) |
| DECtalk Paul | 0.73 (+2.8) | 0.67 (-5.7) |

The 7-question result (kt2 0.86 wh fall vs hb 0.29) was noise. On 30, L's
wh falls are the weakest by median. Wh-questions are synthesized as
statements (Synthesizer maps them to .major), so this is the statement
contour on short utterances, not question handling.

## Clip M: best by ear (2026-12-08)

L split "last" mid-vowel across two recordings of the word (LJ015-0105 and
LJ009-0124); Camden heard "lahhst". joinLocation 0.5 (join cost scaled by
how audible a seam is at that point in the phone, dearest in stressed
vowels) takes "last" whole from one recording and cuts joins in the
three-sentence clip from 101 to 81. Camden on M: "the best one yet", no major
instability, minor gripes he can't name yet. Candidate default:
L + joinLocation 0.5, pending the scorecard.

Scorecard on M and neighbours: joinLocation 0.5 (M) 168+39 = 207 errors,
joinLocation 1 213, against L's 170; rough joins per second fall 0.42 to
0.37 and 0.33, wh fall 0.50 to 0.63. M costs recognition errors beyond
noise while Camden hears it as the best version: ear wins, the regression
is recorded for the next round. Phrase-break threshold 0.3 / 0.4 on L:
176 / 182 errors, pauses per second over real 1.16 to 0.95 / 0.77.
(The lb30p40 run broke on a mid-run script edit and was dropped.)

M is now `Synthesizer.useApprovedSettings()` (`--set preset=1`), verified
byte-identical to the clip sent.

## Join location: where M lost clarity (2026-12-08)

M (joinLocation 0.5) scored 207 errors against L's 176. Most of that gap is
selection churn: any selection change swaps about 40 recognition errors each
way (lb30 to ljl05: 64 new, 45 fixed). A paired sign test over the 205 big-set
sentences put the loss at p=0.05 (42 worse, 25 better), so borderline real.
joinLocation 0.25 (206) was no better than 0.5.

Mechanism tried: the penalty pushes seams out of vowels into consonants, where
place and voicing cues sit. nuc05 charges the penalty only inside stressed
vowels and diphthongs (joinNucleusOnly=1). Big set 148 vs L's 147 (sign test
p=1.0, 27 worse, 26 better); small sets 38, still M-like (L 29). Total 186.
Waiting on Camden's ear (consonants-M vs consonants-N) before it replaces M.

## Wh-question endings that climbed (2026-12-08)

"What are you reading these days?" ended 146 to 281 Hz on "days?", checked
with two trackers (YIN and the epoch tracker). Unit pitch is read only at
mid-phone edges, so a final vowel whose second half climbs cost nothing.
tailPitch reads the last voiced YIN frames before the boundary of the
utterance's final vowel (or its pause-final diphone) and charges a rise above
target beyond pitchTolerance; yes/no endings are exempt. Stored epochs could
not be used: the epoch tracker drops out on these breathy climbing endings.
Reading tails for every pause-final unit at load cost 40 s; reading them for
the final diphone's 2-beam shortlist costs nothing measurable.
tail1 (N + tailPitch 1): errors 147 big / 38 small (N 148/38), wh30 fall 0.667
(N 0.467, M 0.633), yes/no rise unchanged 0.767. "days?" now ends near 150 Hz.
Still rising mildly: "out?" (+4.5 st inside AW), "bridge?".

## iPhone (2026-12-08)

Registration needed a phone restart: axassetsd reads the audio-unit list once
at startup and never sees an extension installed later. The component manager
also lists no speech units to an app, so the activator instantiates by
description. Self-test (`--selftest` launch argument) renders 4.4 s through
AVSpeechSynthesizer.write in 3 s on an iPhone 14 Pro Max with the full 3.8 GB
pool; the recognizer transcribes it exactly.

## iPhone memory (2026-12-08)

iOS fell back to Samantha because jetsam killed the extension at 275 MB while
it loaded the voice ("killing_specific_process ... SynthCorpusExtension
(per-process-limit) 281617KB"). Measured on the Mac (phys_footprint):
unit table 405 MB (two heap [Float] cepstra per unit, 290 B/unit, 939,307
units), selector setup +104 MB (all corpus phones held at once), lexicon
131 MB (each pronunciation kept the parser's scratch buffer at its grown
capacity). Full load peaked at 948 MB.
Fixes: cepstra inline at half precision, f0 as Float with 0 = unvoiced,
pool positions UInt32, context packed (unit stride 92 B); units.bin mapped;
corpus phones streamed one chain at a time; exact-size pronunciation copies.
Load now peaks at 170 MB, takes 1.7 s on the Mac and 1.3 s on the iPhone.
23 of 24 eval sentences render byte-identical; the other differs by a
half-precision tie, recognition unchanged (9/231).
tnl1 (T with joinLocation 1): errors 200 (T 185). Stronger vowel penalty
is a dead end.

## iPhone idle limit (2026-12-08)

With load fixed, iOS still killed the extension whenever it went idle:
"exceeded mem limit: InactiveHard 60 MB" at 142 MB. Every kill meant a
0.9 s reload before the next utterance. Mac breakdown (phys_footprint):
units 88 MB, selector tables 21, lexicon 45. Units file version 2 has
records laid out for reading in place from the mapped file (clean pages
do not count); the lexicon keeps the dictionary text plus a sorted line
index and parses on lookup. Mac load 155 MB to 36 MB; iPhone 17.5 MB
after load, 18 MB after a render. Renders are byte-identical on all 24
eval sentences; synthesis about 5% slower warm.

## Final fall (2026-12-08)

Many wh-questions still ended flat or drifting up ("bridge?", "today?",
"out?"): the tail rise cost only stops climbs above the target. tailFall
charges the final vowel for falling less than 2 semitones across the
unit's left half (YIN, first versus last three voiced frames), yes/no
endings exempt. tf2 (T + tailFall 2): errors 185 (T 185), wh30 fall 0.767
(T 0.667), small-set wh fall 0.857. Weight 1: 184 errors, 0.733; weight 4
lowers wh30 to 0.724. Opt-in until Camden hears it.

## Duration strictness, again (2026-12-08)

"soaked" is heard as "sent": the selector cut K to 30 ms (20 + 10) and OW
to 100 ms. Tightening duration fixes that sentence but loses overall, on
tf2: durationTolerance 0.5 errors 220, 0.3 209, duration weight 3 216
(tf2 185; big set 147 to 173-185). Dead end at the current voice, as on
the old small set; the "soaked" fix has to be local (K closure length),
not a global duration tightening.
A plosive-only floor (charge a P/T/K/B/D/G half below 0.6 of expected)
also fixes "soaked" but loses overall: weight 1 errors 203, weight 2 190
(tf2 185). Reverted. One word is inside the selection churn (about 40
errors each way for any change); leave "soaked" alone.

## Fast rates: WSOLA versus PSOLA (2026-12-08)

VoiceOver speaks at 160%, sped up by WSOLA. Pitch-synchronous PSOLA
(drop whole periods over REAPER epochs) recognised the same at 1.6x
(8/231 both) and worse at 2.2x (18 against 13), and is 3x slower. Not
shipped; clips rate160-wsola / rate160-psola wait on Camden's ear for
metallic quality, which recognition cannot score.
Selecting for the rate instead (predicted lengths and pauses divided by a
selection rate, WSOLA for the rest): aiming at 1.2/1.4/1.6 only shortens
the selection by 5/8/11% (LJSpeech has few naturally fast units), and
recognition at 1.6x falls from 8/231 to 10/11/20. Harmonicity unchanged
(8.7 to 8.9 dB against 8.8). Reverted; plain WSOLA stays.

## Scoring: normalized references (2026-12-08)

The big set compared raw LJ text ("Mr.", "etc.", "Esq.") against
normalized transcripts ("mister", "et cetera", "esquire"): 13 false
errors in every run. scorecard.sh now normalizes the references too.
Recent runs, big-set errors before and after: lb30 147/134, nuc05
148/135, tail1 147/134, tf2 147/134, dt05 185/172, ss2 149/136. The
shift is uniform, so no earlier decision changes; history.tsv rows
before this commit use the old count.

## VoiceOver latency on the iPhone (2026-12-08)

From the device log (ssml received to render done), 40 real VoiceOver
requests: median 0.13 s, longest 0.28 s for 171 characters, about
1.6 ms a character. Short labels feel immediate. A long paragraph in
Read All would wait about 1 s before speaking, since the extension
renders a request whole; streaming sentence by sentence is the fix if
that is noticed, but the offline render block has no safe way to wait
for audio not yet made, so it is left until it matters.

## Silent edges (2026-12-08)

Short VoiceOver strings gained a syllable: "Dismiss" heard as
"Dismissing", "Do Not Disturb" as "disturb her", "iMessage" as
"iMessaged". The renders ended at speech level (-27 dB): the closing
pause unit comes from a pause inside a corpus sentence and carries the
next word's onset. silenceEdges zeros everything before the first and
after the last phone boundary beyond a 20 ms grace, with 10 ms ramps.
Short UI strings misheard 13 to 9 of 44. Scorecard se1 (tf2 +
silenceEdges): errors 130 + 35 = 165 against tf2's 134 + 38 = 172 on
normalized references; yes/no rise 0.733 to 0.867, wh fall 0.767 to
0.800. Selection is unchanged, so this is not churn. On by default.
Inner pauses too (silenceInnerPauses, sip1): errors 122 + 35 = 157
against se1's 165; pause rate 1.147 to 1.180 of real. May strip the
breaths Camden approved, so opt-in until he compares the clips
pauses-as-now / pauses-silenced.

## Why silencing inner pauses scored better (2026-12-08)

Camden: the silenced pauses held no breaths, so find out what removing
them fixed. Nothing, it turns out. The scorer prefers clean gaps.

- What was removed: 325 segments, median 237 ms, at -37 dB relative to
  the utterance (p90 -32), broadband (centroid 2.4 kHz), unvoiced
  (autocorrelation peak median 0.22), louder in the first quarter
  (-35) than the last (-41). Room tone plus the previous word's decay.
- Real LJSpeech pauses (249 between-word gaps over 100 ms in the
  held-out recordings) sit at -36 dB median, 311 ms. Ours match.
- Level sweep on the se1 renders, ASR only: pause content -12 dB:
  131 errors; -30 dB: 121; -60 dB: 122; zeroed: 122; se1 as is: 130.
  The gain appears between -49 and -67 dB relative to speech.
  Same spectrum with random phase (no decay): 134. Decay flattened:
  125. Noise around ±5 errors, so neither shape test is conclusive.
- Oracle: gating the real recordings' pauses drops SpeechTranscriber
  errors from 71 to 54 of 3211 words. The recognizer segments better
  across digital silence on real speech too, more than on ours.

So sip1's 157 is a scorer artifact, not a defect in the pauses.
silenceInnerPauses stays off. Scorecard comparisons must hold pause
gating fixed, or the gating difference will swamp the change under test.

## Spelled letters (2026-12-08)

ChatGPT: fixed at 41a3a75 (read as "chat" + spelled "G P T"), shipped
in build 11. Recognized correctly at 100% and at VoiceOver's 160%
(`voicebuild batch --rate 1.6`, the extension's WSOLA stretch).

Letters in general are weak. 200 random 2 to 4 letter acronyms,
exact match: 138 at 100%, 118 at 160%. Oracle: a built-in macOS voice
read 40 of them through the same recognizer and got 26 exact (Z wrong
25%, V 30%), so the recognizer has its own floor on letters.

- Ours at 160%: V wrong 20/34 (heard B, P, D, "the"), Z 18/34 (heard
  C), N 6/26 (heard M or "and"). Everything else under 20%.
- Dead end: a pause between spelled letters (letterPause, each letter
  ending like a list item). 160%: none 118; 60 ms 86; 200 ms 99;
  300 ms 98. Silencing those pauses did not help, so the units chosen
  before a pause are the problem ("em" + pause + "tee" heard as
  "empty"), not the pause content. Reverted.
- Pitch-based charge on V halves with no edge pitch: V errors 20 to
  10, but charging Z, ZH and DH too took the scorecard from 185 to 227
  (DH is 27% devoiced and common); V alone 192. Superseded, removed.
- Z: only 2% of Z edges carry YIN pitch (V 42%), so pitch cannot tell a
  voiced Z from an S. Voice bar (energy share under 300 Hz, middle
  half of the phone) does: median Z 0.0096, S 0.0009, V 0.25; the top
  quarter of Z is above 0.047. Most LJSpeech Zs are devoiced.
- fricativeVoicing: charge Z and V before a vowel (both halves: the
  Z-vowel unit and the unit closing on the Z) by how far the bar falls
  short of 0.05 (Z) or 0.2 (V). Charging only the Z-vowel half left
  lone "Z" heard as "See"; with both halves "Z", "Zebra", "Zero" are
  recognized. Acronyms at 160%: 118 to 130 of 200 (Z wrong 18 to 12,
  V 20 to 14). Scorecard zvv 152 + 33 = 185, as def11. Prevocalic Z
  and V are rare in running text, so nothing else moves. On by
  default.
- N heard as "and" (or M): the oracle voice gets the same ("L and D",
  "QC and Q", "S and Z" from 12 N strings), so most of it is the
  recognizer's prior for "and". Not pursued.

## Streaming long requests: not needed (2026-12-08)

Hypothesis: Read All paragraphs wait about a second because the whole
request renders before any audio. Built sentence-by-sentence streaming
(SentenceSplitter plus a render block that waits on a condition).
Measured on the iPhone with the self-test, which now speaks a warm-up
word first so the timed request finds the extension running, as under
VoiceOver:

- Cold start (extension launch plus voice load): 0.65 to 0.78 s to
  first audio, the same for one sentence or a paragraph, streaming or
  not. This is the second that was seen.
- Warm, whole-request rendering: one sentence 0.14 s; a 27 s paragraph
  0.13 to 0.16 s.

Nothing left for streaming to save, so it stays out; the warm-up
self-test stays in. If cold start matters, the voice load (mmap plus
lexicon index) is the place to look.

## VoiceOver's lowered element types: PSOLA stays (2026-12-08)

VoiceOver speaks element types ("Button", "Heading") at pitch -15%,
which the extension meets with PSOLA, the source of the metallic sound.
Tried meeting it by selection instead: every pitch target times 0.85.

- Usual pitch weight 4 with 2 st tolerance: UI strings moved -0.8 st
  of the -2.8 asked. Weight 12, no tolerance: -2.2 st on the UI set.
- On 30 element-type strings at 160% (median shift against the same
  string unlowered): PSOLA -2.86 st, 7 of 47 words misheard; selection
  -0.85 st, 12 of 47 ("Heading" heard as "Heather"); unlowered 5 of 47.
  Short words have too few low-pitched recordings of their diphones.

Reverted. PSOLA at a fixed 15% on two-syllable words is the better
trade.

## Word endings and join loudness (2026-12-08)

Held-out set, words lost by the recognizer, ours against the real
recordings: "-ed" words 11/185 (5.9%) against 1/173 (0.6%); all words
3.9% against 2.1%. Word-final D, T, Z, N, S durations match the real
recordings (median 40 ms for D before a consonant in both), so length
is not it (checked again on held-out renders, see below). "-ed" words
carry 2.5 joins each against 1.5 for other words, and lost words carry
more joins than kept ones of their kind, clustered in the final D or T
and the phone before it ("framed": F R| EY M| D).
`batch --phones` and `evaluate --save` write phone and join timings.

Pitfall: `batch` loads the whole voice, including the 205 held-out
recordings, so on held-out text it can copy the speaker. Batch on the
big set gave 118 errors where the scorecard (evaluate, held out) gives
152. Use evaluate for anything held out.

Dead end: codaJoin, an extra charge on a join in a word-final D or T
or the phone before it. Batch (not held out): 118 to 110, "-ed" lost
11 to 3. Held out (scorecard): cj1 153 + 42 = 195, "-ed" 11 to 8; cj3
209. Reverted. Pricing every nasal join at 1.5 instead of 0.6 (batch):
"-ed" 11 to 7 but 129 errors. Reverted.

Join loudness: the level step across 15 ms either side of a join in a
vowel or sonorant has median 3.6 dB (31% over 6 dB), against 2.4 dB
mid-phone with no join and 2.7 dB in the real recordings (26%).
joinGainMatch (opt-in) takes a share of the step beyond 1.5 dB out of
the audio after the join, easing back over 40 ms: share 1 brings the
median to 3.2 dB (27% over 6 dB). Recognition 118 / 114 / 118 errors
at shares 0 / 0.5 / 1 on the held-out set: no change, as expected for
smoothness. Awaiting Camden's ear (clip join-gain-ab).

**Four held-out folds** (`eval/folds.sh`, 820 utterances, offsets 8, 24,
32, 48 of every 64th). Base 654; beam 39 and 41 give 656 and 654, so a
null change moves the total by a few errors. Nucleus-only join
placement 618 (better on three folds of four): now the default. The
final-fall settings (tf2) also 618, still waiting on Camden's ear.
Dead end: joinGainMatch=1, 663 (fold 8 down 11, the other three up).

**Teacher ensemble, held-out scores** (205 sentences against the real
recordings; every teacher was trained on all of LJSpeech, these
sentences included):

| voice | pitch corr | pitch err st | duration err | MFCC |
|---|---|---|---|---|
| VITS (MIT) | 0.778 | 2.45 | 0.251 | 27.9 |
| Piper (teacher only) | 0.708 | 2.86 | 0.275 | 29.8 |
| Tacotron 2 (Apache) | 0.399 | 4.08 | 0.296 | 35.4 |
| ours | about 0.31 to 0.43 | about 3.6 to 3.9 | 0.348 | 39.4 |

VITS beats Piper on every measure; Tacotron's pitch is barely better
than ours, so it is a weak intonation teacher.

Two teachers never trained on LJSpeech score near our own level on
the same 205: Linnet (Apache 2.0, VoxRT linnet-en-35m, voice f1) 0.411,
Kokoro (Apache 2.0, af_heart) 0.333. Different speakers, so a lower
match is expected, but it also means part of VITS's and Piper's lead
may be memorized held-out sentences.

**Dead end: teacher audio as intonation training data.** The
per-vowel tree, scored on the 205 real held-out sentences (mean
per-sentence correlation): LJSpeech alone 0.507; plus Piper 0.496;
plus VITS 0.500; plus both 0.495; Piper alone (2000 new sentences)
0.306; VITS alone 0.368. Extra teacher vowels (35k on top of 80k)
change nothing, so the limit is the tree's text features, not data.
Teachers stay useful where LJSpeech has no examples (questions,
screen-reader strings), not as more of the same.

**Word rarity in the intonation model, shipped.** Refit on LJSpeech
alone (no Piper) with the rarity features: four folds 618 to 597 errors
(better on three of four); scorecard pitch correlation 0.423 to 0.436,
statement-final fall -6.06 to -5.26 st (real -3.70), wh-question fall
0.86 to 0.71 (two of 14), errors 175 to 190 on the single big set
(inside its noise). The LJSpeech-plus-Piper refit scored pitch 0.422
and wh fall 0.57. The old model is build/teacher/intonation-mix.plist
(and intonation-mix-pre-rarity.plist). Clip intonation-ab, unjudged.

**Word-final D and T gain, shipped (3 dB).** On the 820 fold sentences
the speaker's final D/T in "-ed" words is 60 ms and 11.6 dB under the
phone before; ours 50 ms and 12.5 dB (an earlier count said 70 ms and
10.0 dB: it added a frame to every aligned phone, whose end frame is
the next phone's start) (the same in the base and rarity
renders, so the 39 against 28 lost "-ed" words between those two is
selection churn). A gain on every word's last D or T (5 ms ramps; no
selection change): 0 dB 597, 1.5 590, 3 579 (all four folds better),
4.5 582, 6 588. Not yet tried: lengthening the final stop.
Dead end: lengthening the final stop's closure (the quietest 5 ms frame
before the release, Hann overlap-added): +10 ms 629, +20 ms 630,
against 579 for the same build without it (rerun reproduced 579
exactly). Lost "-ed" 36 to 38 and 40. Reverted.

Corrected alignment lengths (end frame minus start frame): our speech
time is 0.976 of the speaker's (median over 819 fold sentences). Before
a word-final stop, vowel and nasal lengths: real V+D 80 ms, V+T 120,
N+D 60, N+T 50; ours 70, 110, 55, 51. Final D voicing (energy share
under 300 Hz) is no lower than real (median 0.49 against 0.46).

tf2 (tailPitch 1, tailFall 2) on the current defaults: four folds 579
to 575 (neutral on clarity). Clip questions-ab sent; waits on Camden.

**Headroom against the real speaker (four folds).** The real recordings
of the 819 fold sentences: 358 errors (2.5%); ours 579 (4.1%). Words
only we lose: 348 (309 mid-sentence); only the speaker loses: 130; both
179. The largest single group is function words ("a" 13, "in" 12, "the"
11, "and" 10, about 50 in all), but on those words our duration (within
10 ms per word), level against the sentence (all -1.8 dB, real -2.3)
and joins (1.57 near lost ones, 1.39 near kept) match the speaker. The
gap is spread over content words; no single cause found yet.

**Same-word preference, shipped (otherWord 1.5).** wordkeys.bin gives
each unit half's source word; selection charges a half cut from another
word. Four folds: 0 579, 0.5 571, 1 548, 1.5 542, 2 558 (fold 8 worse at
every weight, the other three better). Scorecard at 1 against the same
default: errors 180 to 165, UI phrases 11 to 7, rough joins 0.378 to
0.361, pitch correlation 0.438 to 0.427, final fall -5.26 to -5.08 st.
The first runs scored 579 at every weight: evaluate's held-out copy of
the voice dropped the keys (fixed with UnitDatabase.filtered).
The app's voice-bundle units.bin (compact encoding) gives an identical
wordkeys.bin.
Dead end: preferring units whose source word had the same word before
it (pair keys, 65% of held-out word pairs occur in training), on top of
otherWord 1.5: 0.5 542 (tie), 1 582, 2 597, against 542. Reverted.

**Paired intervals on the four folds** (eval/paired.py for recognition
errors, eval/paired_metric.py for evaluate's per-sentence metrics;
2000 bootstrap resamples over 819 sentences). Recognition differences
of 20 to 40 errors are inside the 95% interval for any selection change
(beam 39 against 41: -2 [-17, +13]; join 1.4: -24 [-62, +13]).
MFCC distance to the real recording is far tighter:
- same-word preference: errors -37 [-85, +6], MFCC -0.49 [-0.59, -0.41],
  pitch correlation -0.015 [-0.025, -0.004]. Kept.
- rarity intonation model: errors -21 [-68, +26], pitch correlation
  +0.016 [+0.005, +0.027], MFCC -0.006 (none). Kept.
- join 1.4: MFCC +0.001 [-0.041, +0.045]; join 0.7: +0.047; duration 2:
  +0.137 [+0.083, +0.191] (worse). Defaults stay.
- word pairs 0.5: errors 0 [-33, +31], MFCC -0.098 [-0.153, -0.042].
Use both: a recognition gain with no spectral or pitch support is churn.

**Camden, 2026-12-09, build 15 on the phone:** "It's so much more
stable." Self-test on device: no problem, 5.2 s of audio in 0.12 s,
first audio 87 ms after the request.
