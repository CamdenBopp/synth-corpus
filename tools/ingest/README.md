# Voice ingestion and listening checks

Run from the Synth Corpus checkout. The default command scans local recordings, stages symlinks to eligible files in a new run directory, aligns the words and sounds, checks for bad alignments, builds a candidate bundle, and exercises it at 1× and 1.6×. It never installs or publishes a voice. The original audio and the playback settings stay unchanged.

Use Python 3.10+ with NumPy and SciPy, Xcode with the macOS 26 or newer SDK, macOS 26 or newer with Apple's local en-US SpeechTranscriber asset, and the CMUdict checkout described in the [project README](../../README.md). On-device speech recognition runs as a separate executable. The tool does not request model downloads. The chapter route also uses the local ffmpeg executable. Only use recordings and texts you have rights to process. Nothing from a submitted corpus is committed by the tool. Keep runs outside version control, since logs contain transcripts, filenames and excerpts.

## Build a candidate

For a narrated book, put matching pairs such as `01.mp3` and `01.txt`, `02.mp3` and `02.txt` in one directory. Use one speaker, English chapter text in UTF-8 and one chapter per recording. Other supported inputs include WAV, FLAC, M4A and AIFF. The chapter cutter processes one chapter at a time. It matches on-device word timings against the text, requires both cut edges to match, and chooses quiet boundaries. It skips poorly matched stretches and unexpanded digits. Check the retained seconds in `chapters.json`. Unexpectedly low coverage warrants a transcript check.

```sh
python3 tools/ingest/voice.py --chapters /path/to/chapters --out build/narrator-01
```

For an existing LJSpeech-style dataset, supply mono 22,050 Hz 16-bit PCM files under `wavs/ID.wav` and `metadata.csv` lines containing `ID|original text|normalized text`. IDs may contain ASCII letters, digits, underscores and hyphens. The optional acoustic model below reuses an earlier training run. Omit it to train the aligner from the staged corpus.

```sh
python3 tools/ingest/voice.py --corpus /path/to/dataset \
  --model build/align/acoustic-model.plist --out build/narrator-02
```

- Add `--scan` to check recordings and text only. Omit `--model` in this mode. Alignment and listening checks require a full run.
- Add `--exclude rejects.txt` to withhold reviewed IDs, one per line, on the next build. Each run needs a new output directory. Preserve chapter order and contents when reusing IDs.
- Use `--probes path.txt` for one sentence per line and repeat `--set key=value` to match deployment. The default uses the speech extension’s balanced preset 4 and 74 probes including longer passages.
- A six-column `segments.tsv` beside the resolved WAV directory supplies ID, chapter start and end in seconds, match fraction, normalized text and recognition output. Matching IDs and text reuse that transcript. Discard stale sidecars when replacing recordings. The generated chapter route reuses the same recognition pass for cutting and checking. It cannot independently validate every word.

## Audit a bundle without rebuilding

```sh
python3 tools/ingest/voice.py --corpus /path/to/dataset \
  --audit /path/to/voice --alignments /path/to/alignments.tsv \
  --out build/narrator-audit
```

Use the exact alignment file that determined the bundle's utterance order. A new build records this path in `voice-input.json`. When filtering occurred it points to `selected.tsv`. An audit reports proposed exclusions and leaves the existing bundle and index order intact. The trace verifies both phones in each selected unit against the source. The trace's utterance and position indices are zero-based. Source times cover the aligned phone pair. Fast playback uses a nonlinear time stretch, so only normal speed receives phone timestamps and splice analysis.

## Read the result

Open `review.html` and jump by heading through up to 24 examples. The queue rotates among issue types. Each player has a descriptive label and a WAV link. Fast examples include normal playback. Localized normal-speed problems include the source audio where available. Excerpts have short fades at newly cut boundaries. Full output stays in `normal/` and `fast/`. Use `sources.json` and `samples.json` for all findings. A row can have several issues. A warning is a reason to listen.

- **CLEAR** returns 0 when the requested checks produced no findings.
- **REVIEW** returns 2 when there are findings and no blocking condition.
- **HOLD** returns 3 for no usable material, incomplete or mismatched alignment coverage, unusable renders or word error rates above 5% at 1× or 9% at 1.6×. These are initial operating thresholds. The word error rate counts minimum substitutions, insertions and deletions over reference words after basic normalization. It measures recognizer disagreement.
- Other failures such as an unavailable recognizer or an invalid trace stop the run. Require a completed `summary.json` and the appropriate exit status in automation. A scan-only result covers source material alone.

The staged build withholds unreadable, silent, extremely short, severely clipped or digitally interrupted clips, major transcript mismatches and explicitly rejected IDs. It also withholds a final aligned vowel under 100 ms and over 18 dB below typical speech when the last reference word also disagrees with recognition. This deliberately combines two signals. The quarantine is reversible by returning to the original recordings. Speech-like spelling differences with a single matching dictionary pronunciation are suppressed on source clips.

The remaining checks include unusual levels, spikes, high-frequency bursts, weak periodicity, pitch peaks, ending movement, vowel length, pauses, discontinuities across vowel joins, selection substitutions and new recognition errors at speed. The reflection check looks for a repeatable real-cepstrum peak between about 15 and 45 ms. Pitch harmonics can resemble reflections. Diffuse reverb, double voicing, the intended emotion of a question and subtle codec damage still need a human judgment. No denoiser, pitch correction or dereverberation is applied.

## Reproduce the tests

```sh
python3 -m unittest discover -s tools/ingest
python3 tools/ingest/challenge.py /path/to/dataset -n 100
```

The paired challenge selects reproducible 3–15 second clips. It checks unmodified recordings and in-memory variants containing a 15 ms digital gap, a one-sample impulse, hard clipping, an abrupt start, or a single delayed copy at 17, 23 or 34 ms. Copy amplitude is relative to the original. The reflection detector must recover the delay within 0.1 ms. Other tests count a matching flag anywhere in the file. Untouched flags are reported separately. These are engineering tests, with no independent listener labels.
