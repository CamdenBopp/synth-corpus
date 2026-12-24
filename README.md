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
$V say build/voice $D build/lts.plist "Hello there." -o hello.wav --set preset=4
```

The speech extension uses the balanced preset (`--set preset=4`). It favors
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
