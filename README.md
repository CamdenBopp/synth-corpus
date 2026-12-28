# Synth Corpus

A unit-selection text-to-speech engine in pure Swift, MIT licensed, with no
neural networks anywhere in the synthesizer. It speaks by choosing and
joining pieces of real recorded speech from the LJSpeech corpus, and it
installs as a system voice on macOS and iOS, so VoiceOver, Spoken Content
and any app using `AVSpeechSynthesizer` can use it.

Everything is deterministic: the same text gives the same audio, sample for
sample.

## What's in it

- `Sources/SynthText`: text normalization (numbers, dates, URLs, acronyms,
  app and interface names), a CMUdict lexicon, trained letter-to-sound
  rules, a stem-plus-suffix fallback, homographs, and SSML handling.
- `Sources/SynthAlign`: an HMM forced aligner that cuts the corpus into
  phones.
- `Sources/SynthDSP`: MFCCs, YIN, a Swift port of Google's REAPER epoch
  tracker (Apache 2.0, see `NOTICE`), time stretching and PSOLA.
- `Sources/SynthVoice`: the diphone database, Viterbi unit selection with
  target and join costs, regression-tree models for intonation, duration
  and phrase breaks fitted on the speaker's own recordings, and the
  concatenator.
- `Sources/voicebuild`: the command-line tool that builds a voice and
  evaluates it.
- `apps/SynthVoice`: the macOS and iOS host apps and their Audio Unit
  speech extensions (`xcodegen` project).
- `eval`: the recognition scorecard, four-fold held-out tests and paired
  bootstrap tools.
- `docs/direction.md`: the engineering log, every measurement, and every
  dead end.

## Building a voice

For a new narrator, start with the [automated ingestion and listening checks](tools/ingest/README.md).
They accept paired audio and text chapters or a segmented corpus, stage a
candidate voice and generate a VoiceOver-friendly review at 1× and 1.6×.

The voice data (about 3.8 GB) is not in this repository. Build it from
[LJSpeech 1.1](https://keithito.com/LJ-Speech-Dataset/) and
[CMUdict](https://github.com/cmusphinx/cmudict), placed in
`corpora/ljspeech/LJSpeech-1.1` and `corpora/cmudict/cmudict.dict`:

```bash
swift build -c release --product voicebuild
V=.build/release/voicebuild
D=corpora/cmudict/cmudict.dict
LJ=corpora/ljspeech/LJSpeech-1.1
$V lts $D build/lts.plist
$V align $LJ $D build/lts.plist build/align
$V voice $LJ build/align/alignments.tsv build/voice
$V epochs $LJ build/align/alignments.tsv build/voice
$V intonation-fit $D build/lts.plist build/voice/intonation.plist $LJ build/align/alignments.tsv
$V duration-fit $D build/lts.plist build/voice/durations.plist $LJ build/align/alignments.tsv
$V break-fit $D build/lts.plist build/voice/breaks.plist $LJ build/align/alignments.tsv
$V word-keys build/voice build/align/alignments.tsv
$V say build/voice $D build/lts.plist "Hello there." -o hello.wav --set preset=6
```

The speech extension uses preset 7 when the bundled voice includes the
[hybrid timing tables](eval/alignment/README.md#hybrid-voice). It uses
preset 6 for ordinary voices.

For the latest voice settings, use `--set preset=13` with `say` or `batch`.
[Cadence](tools/ingest/selection.md) favors longer runs of recorded speech
at normal speed and uses an optional learned join score at higher rates.
It also checks what follows an initial S or SH in the source recording
and reduces the chance of an extra vowel before a stop. Run the
[word onset checks](tools/ingest/README.md#verify-word-starts-after-a-change)
to test a voice after changing its recordings or settings.

Preset 11 (Clarity) scores how well each recording matches the target
spectrum and adjusts timing at faster rates. Preset 12 (Flow) adds word
boundary and articulation costs. Presets 11–13 work with the original
audio pool and do not require a separate room-reduced copy.

All presets check words with multiple recording changes and a pitch jump
of at least three semitones. The selector retries that word and its transition
to the next word, favoring longer runs from one recording. It keeps the
replacement only if the jump shrinks, joins decrease and phone durations
stay close. Use `--set continuity=0` with `say` or `batch` to reproduce
the previous selection. The room reduction settings are independent.

Preset 10 adds a light pass to preset 9 for fading low and middle
frequencies. Use `--set preset=10` with `say` or `batch` and the same
hybrid bundle with `dry.pcm`. With `batch --rate 1.6`, the time stretcher
uses preset 9 to choose frame positions and plays the processed audio.
Swift callers can use `useFocusedSettings()`, request
`synthesize(text, includeRateGuide: true)` and pass `result.rateGuide`
as the stretcher's `guide` when changing speed.

Preset 9 combines [source and output room reduction](tools/room/README.md)
with preset 8. Use `--set preset=9` with a hybrid bundle containing
`dry.pcm`. The original audio remains available through `--set preset=8`.

Preset 8 is an opt-in refinement of preset 7 for the same hybrid bundle.
Use `--set preset=8` with `say` or `batch`. It adjusts unusually high
statement accents, favors voiced V before voiced stops, and gives the
prefix of “unread” secondary stress. It compares vowel levels within
a phrase, softens bright vowels and sibilants, and shortens quiet minor
breaks to 75 ms when the audio permits. Yes/no questions retain their
pitch targets. Use `--set preset=7` to reproduce the original hybrid.

For a lighter room sound, try `--set preset=8 --set decayReduction=0.26`.
Set this option after the preset. The default is 0 (off). Values from 0
through 1 bound the fractional low-band attenuation during a decay.
The pass runs on joined speech before rate conversion. It estimates fading
energy in two frequency bands during vowels and sonorants. It leaves
pauses, obstruents and the first 30 ms of each voiced run alone. This
can also reduce natural vowel tails. It does not estimate or invert a
room impulse response. Original recordings and unit tables stay unchanged.

Preset 6 measures pitch on both sides of
voiced joins near word boundaries and eases abrupt changes over up to
45 ms per side. It leaves the final word of yes/no questions alone.
Use `--set preset=6 --set wordPitchSmoothing=0.5` for a lighter effect,
or `--set preset=5` to keep the original pitch.

Preset 5 compares both recordings before
and after a proposed join, sliding the cuts together to preserve timing.
Vowels get longer blends than stops. For comparisons, disable either
change with `--set bidirectionalSearch=0` or `--set phonemeFades=0`
after `--set preset=5`.

The balanced preset (`--set preset=4`) favors
voiced vowels in rising question endings, shortens quiet gaps at minor
breaks and before long final K releases, and adjusts unusually loud
sibilants and quiet interior words.

The previous smooth preset (`--set preset=3`) matches
levels across vowels and sonorants and adjusts the crossfade to the similarity
of the two waveforms. The fluent preset (`--set preset=2`) uses the same
recordings and timing without these changes. Both favor longer stretches of
one recording and check pitch across consonants. Use `--set preset=1` for
the original selection settings.

The apps read the voice from `build/voice-bundle`: the voice directory plus
`cmudict.dict`, `lts.plist`, and CMUdict's license as `cmudict-LICENSE`
(its terms require the notice wherever the dictionary is redistributed). Then generate the Xcode project with
`xcodegen` in `apps/SynthVoice` and build the `SynthVoiceHost` (macOS) or
`SynthVoiceiOS` scheme. Set your own development team and bundle
identifiers in `apps/SynthVoice/project.yml`.

## Tests

```bash
swift test
```

## Licenses

The code is MIT (`LICENSE`), except the REAPER port, which stays Apache 2.0
(`NOTICE`). No GPL code is used or linked. LJSpeech is in the public domain;
CMUdict is BSD-style, and `NOTICE` carries its notice for the entries in
`Homographs.swift`. The optional teacher scripts in `tools/teacher` run
only permissively licensed models and are never part of the synthesizer.

A voice built from LJSpeech is made of one real person's recorded speech.
The recordings are public domain, but think about how you present a voice
that sounds like her, and don't use her name for it.
