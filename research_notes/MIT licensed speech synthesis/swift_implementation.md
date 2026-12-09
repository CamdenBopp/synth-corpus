# A pure-Swift deterministic TTS toolkit for building macOS system voices

Scope as revised by the user mid-task: Apple platforms only (macOS first). Accelerate/vDSP, AVFoundation and other Apple frameworks are fine and preferred. The goal is a Swift toolkit that makes it easy to build our own macOS system voices from public-domain audio such as LJSpeech, using deterministic (non-neural) formant/parametric and/or concatenative/diphone methods. Linux and cross-platform determinism are dropped.

Research date: 2026-12-07. Licenses were read from the GitHub API (`gh api repos/<owner>/<repo>` → `license.spdx_id`) unless another source is named. "none" means GitHub found no license file, which legally means all rights reserved.

A note on one source: several system-voice plumbing facts below come from a local skill, `~/.claude/skills/macos-speech-synthesis-voice/` (SKILL.md plus `references/*.md`). It is written from hands-on experience registering a voice on this machine. It is not an Apple primary source, so its claims are labelled "[local skill]" and should be re-verified on device.

## 1. The AVSpeechSynthesisProviderAudioUnit ('ausp') system-voice extension in Swift, end to end

### Takeaway
A system voice is a host macOS app that embeds an AUv3 Audio Unit extension. The extension's principal class subclasses `AVSpeechSynthesisProviderAudioUnit` (macOS 13+, iOS 16+). It overrides `speechVoices`, `synthesizeSpeechRequest(_:)`, `cancelSpeechRequest()` and `internalRenderBlock`. Once registered, its voices show up in `AVSpeechSynthesizer`, VoiceOver, Speak Screen, Spoken Content and `say`. One extension can serve many voices. The most common silent failure is a wrong `NSExtensionPointIdentifier`: it must be `com.apple.AudioUnit-Speech`, not the AU template's `com.apple.AudioUnit-UI`. Network access is forbidden, so every voice's data must ship inside the bundle.

### Cited Findings
API surface (Apple primary):
- `AVSpeechSynthesisProviderAudioUnit` is available on iOS/iPadOS/Mac Catalyst/tvOS 16.0+, macOS 13.0+ and visionOS 1.0+. It inherits from `AUAudioUnit`. It "receives an AVSpeechSynthesisProviderRequest as input, and extracts audio buffers through the render block." Members: `synthesizeSpeechRequest(_:)`, `speechSynthesisOutputMetadataBlock: AVSpeechSynthesisProviderOutputBlock?` ("send marker information to the host" as `[AVSpeechSynthesisMarker]`), `speechVoices: [AVSpeechSynthesisProviderVoice]`, and `cancelSpeechRequest()` — [Apple docs](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisprovideraudiounit).
- "The system scans and loads voices for audio unit extensions of this type, and the voices it provides are available for use in AVSpeechSynthesizer and accessibility technologies like VoiceOver and Speak Screen." "Network access isn't allowed in speech synthesizers." — [Apple docs](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisprovideraudiounit).
- Apple's sample, "Creating a custom speech synthesizer," uses a host app plus an AU extension. The two share the voice list through App Group `UserDefaults(suiteName:)`. The host calls `AVSpeechSynthesisProviderVoice.updateSpeechVoices()` after changing voices, and "the system takes up to 30 seconds to refresh the list of available voices." On macOS the voices appear in System Settings > Accessibility > Spoken Content > System voice — [Apple sample](https://developer.apple.com/documentation/avfaudio/creating-a-custom-speech-synthesizer).
- In the sample, `speechVoices` maps names to `AVSpeechSynthesisProviderVoice(name:identifier:primaryLanguages:supportedLanguages:)`. `synthesizeSpeechRequest` stores the request, builds a buffer from `speechRequest.ssmlRepresentation` and resets `framePosition`. The render block copies `frameCount` frames and sets `actionFlags.pointee = .offlineUnitRenderAction_Complete` when the source buffer runs out. The sample's render loop force-unwraps `self.currentBuffer!` — [Apple sample](https://developer.apple.com/documentation/avfaudio/creating-a-custom-speech-synthesizer).
- WWDC23 session 10033: create the project from Xcode's Audio Unit Extension app template and choose the "Speech Synthesizer" Audio Unit type, with four-character subtype and manufacturer codes. The extension runs in its own process. Call `updateSpeechVoices` when the voice list changes. Observe `AVSpeechSynthesizer.availableVoicesDidChangeNotification`. The extension does no audio-session management ("managed internally by the Speech Synthesis Provider framework"). It can optionally return markers for word positions within the audio. Installed voices work system-wide, including VoiceOver and third-party apps — [WWDC23 10033 transcript index](https://nonstrict.eu/wwdcindex/wwdc2023/10033/), [Apple video](https://developer.apple.com/videos/play/wwdc2023/10033/), [WWDC notes](https://wwdcnotes.com/notes/wwdc23/10033).

Plumbing details ([local skill] `~/.claude/skills/macos-speech-synthesis-voice/references/xcode-project-and-plist.md`, `audio-unit-implementation.md`, `install-and-verify.md`):
- Two targets. The host macOS app (can be a nearly empty SwiftUI shell) embeds the `.appex` with a Copy Files phase, `dstSubfolderSpec = 13` (Contents/PlugIns). The extension target has `SKIP_INSTALL = YES`.
- Extension Info.plist keys: `NSExtensionPointIdentifier = com.apple.AudioUnit-Speech`; `NSExtensionAttributes.AudioComponents[]` with `type = ausp`, mixed-case four-char `manufacturer` and `subtype` (auval rejects an all-lowercase manufacturer with "Manufacturer OSType should have at least one non-lower case character"), `tags = ["Speech Synthesizer"]`, `sandboxSafe = true`, `version`, and `factoryFunction` and `NSExtensionPrincipalClass` both pointing at the `AUAudioUnitFactory` class.
- Entitlements: App Sandbox only (`ENABLE_APP_SANDBOX = YES`). "No speech-synthesis-specific entitlement is required," verified against a working speech extension on the same machine.
- The output format is whatever the AU declares on its output bus. The skill's template uses 22,050 Hz mono non-interleaved Float32, which happens to be LJSpeech's native rate, so no resampling is needed.
- `speechVoices` identifiers must be stable and unique. `synthesizeSpeechRequest` gets the chosen voice back as `speechRequest.voice.identifier`, which is how one extension routes to many voices. Changing an identifier between versions breaks users' saved selections.
- Install and verify: Xcode's DerivedData location does not reliably register with the speech registry, so copy the `.app` to `/Applications` and launch it once. If the voice list is stale, `pkill -f SpeechSynthesisServerXPC` and kill `corespeechd`. The verification ladder is `auval -v ausp <subtype> <manufacturer>` → `pluginkit -m -v -i <ext-bundle-id>` → `pluginkit -m -v -p com.apple.AudioUnit-Speech` → `say -v '?' | grep <name>` → `say -v "<name>" -o /tmp/t.aiff "…"` then `afinfo` to check the duration is non-zero. "`say` exiting 0 by itself is not sufficient evidence."
- The skill asserts that speech AUs render offline: the system pulls a whole utterance, so the strict real-time rules relax. It recommends doing the real work in `synthesizeSpeechRequest` and only copying samples in the render block.

Conflicts between sources:
- The local skill says the API needs iOS 17+. Apple's docs say iOS 16.0+ / macOS 13.0+ — [Apple docs](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisprovideraudiounit). The Apple sample page metadata lists macOS 14.5 / iOS 17.5 / Xcode 15.4 for the sample project, while its text says macOS 13 / iOS 16 — [Apple sample](https://developer.apple.com/documentation/avfaudio/creating-a-custom-speech-synthesizer). Apple's class docs win: macOS 13+.
- The local skill describes adding `com.apple.security.network.client` for cloud engines. Apple's docs say network access isn't allowed in speech synthesizers — [Apple docs](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisprovideraudiounit). Irrelevant for an offline engine, but don't design for it.

### Inferences
- Toolkit shape: a SwiftPM package (`VoiceKit` runtime: front end, DSP, voice-bundle reader) consumed by (a) a template Xcode project (host app plus ausp extension) and (b) a `voicebuild` CLI for the offline tools. "Create a voice" then means: run the CLI on a corpus → get a `.voicebundle` directory → drop it into the template's extension Resources and add a `speechVoices` entry → build, install to /Applications, verify with the ladder. A generator script can stamp out unique `subtype` codes and bundle IDs per voice family.
- Ship multiple voices from one extension (one `AVSpeechSynthesisProviderVoice` per bundle) rather than one extension per voice. This keeps one process, one codebase and one install.
- Don't copy Apple's sample force-unwraps or the skill template's `try!` / `mData!`. Guard and emit silence plus Complete, per the project's crash-safety rule.
- Better than "synthesize the whole utterance, then render": synthesize phrase by phrase in `synthesizeSpeechRequest` (or on a worker started there) into a preallocated ring buffer, and have the render block drain it. That cuts time to first audio for long VoiceOver utterances and makes `cancelSpeechRequest()` instant. I have not verified whether the system pulls the render block before `synthesizeSpeechRequest` returns, so test streaming vs whole-buffer on device.
- Emit word markers through `speechSynthesisOutputMetadataBlock` (`AVSpeechSynthesisMarker` with word ranges and byte/sample offsets). Apps that highlight words and VoiceOver's own tracking may rely on them. This needs on-device verification under VoiceOver.

### Gaps
- No Apple documentation found on how VoiceOver drives a third-party voice: whether it sends one utterance per element, how quickly it cancels on focus change, and whether it streams. A logging AU (write each `ssmlRepresentation` and timestamps to os_log) under VoiceOver on device would settle it.
- `AVSpeechSynthesisMarker` initializers and the exact contract of `speechSynthesisOutputMetadataBlock` were not read in detail.
- Whether the host app needs to keep running, or the voice survives the host's removal from /Applications, was not checked.

## 2. Rate, pitch, SSML and latency for VoiceOver

### Takeaway
Everything arrives as SSML in `AVSpeechSynthesisProviderRequest.ssmlRepresentation`. Apple says the SSML carries "pitch, rate, intonation, and more," and its WWDC example uses `<break time="1s"/>` and `<prosody rate="200%">`. The engine therefore needs its own SSML subset parser in Swift and must map prosody rate/pitch/volume onto its duration, F0 and gain models. I found no Apple figure for the latency budget.

### Cited Findings
- `synthesizeSpeechRequest` receives a request whose SSML "describes the text to synthesize and the corresponding attributes for customizing pitch, rate, intonation, and more" — [Apple sample](https://developer.apple.com/documentation/avfaudio/creating-a-custom-speech-synthesizer); see also [ssmlRepresentation docs](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisproviderrequest/ssmlrepresentation).
- The WWDC23 demo adds a 1-second `break` and a `prosody` element with `rate` 200%, passed through `AVSpeechUtterance(ssmlRepresentation:)`. The session notes that SSML is a W3C standard also used by first-party synthesizers, including WebKit's WebSpeech — [WWDC23 10033](https://nonstrict.eu/wwdcindex/wwdc2023/10033/).
- The local skill's template strips every tag with a regex before calling a plain-text engine. That discards rate and pitch [local skill].

### Inferences
- Parse SSML with Foundation `XMLParser` (Apple-only is fine now) into a typed tree: speak, p/s, prosody (rate, pitch, volume as %, relative and named values), break (time and strength), say-as, sub, phoneme (alphabet ipa / x-sampa), mark, emphasis. Store the closed set of elements as an `enum`, not string dispatch. Unknown tags should produce a recorded diagnostic and fall back to their text.
- A rate of 200% for VoiceOver users means durations must scale smoothly with intelligibility intact. Formant/parametric synthesis does this cheaply. PSOLA/diphone concatenation handles roughly 0.5×–2× before artifacts. A screen-reader user at top speed needs more, which argues for rule-based duration compression (shortening vowels and pauses before consonants), not uniform time-scaling.
- Latency: a deterministic DSP engine can render faster than real time by orders of magnitude, so the budget is dominated by front-end work (normalization, lexicon lookup) and by whether the first chunk ships before the whole utterance is synthesized. Target: first audio after the first phrase is ready.

### Gaps
- No primary source on the SSML VoiceOver actually emits (rate encoding, pitch, punctuation verbosity, `<mark>` usage) or on any latency budget (ms to first sample). Measure with a logging AU on device. The `voiceover-internals` skill on this machine may help on the VoiceOver side.

## 3. Offline voice-building tools in Swift: loading/resampling, pitch tracking, epochs, LPC/spectral analysis

### Takeaway
Every analysis stage can be written in Swift on Apple frameworks. `AVAudioFile` and `AVAudioConverter` handle decode and resample. The Swift `vDSP` overlay provides FFT/DFT/DCT, windows, convolve/correlate, dot/sumOfSquares/RMS, downsample and linear interpolation. `vDSP_wiener` (a Levinson Toeplitz solver) or a hand-written Levinson–Durbin recursion gives LPC. YIN is easy to write, and several small Swift YIN implementations exist, though none worth depending on. pYIN's reference implementation is GPL, so reimplement it from the paper. Zero-frequency filtering (ZFF) is a simple, well-studied epoch (glottal closure) detector, a good fit for pitch marks for PSOLA/diphone units.

### Cited Findings
Audio I/O and resampling:
- LJSpeech is mono 16-bit PCM WAV at 22,050 Hz — [LJ Speech page](https://keithito.com/LJ-Speech-Dataset/). This means no resampling is needed if the voice runs at 22,050 Hz, a rate an ausp bus can declare [local skill].
- `AVAudioConverter` supports PCM sample-rate conversion. Its settings keys are `AVSampleRateConverterAlgorithmKey` (string algorithm) and `AVSampleRateConverterAudioQualityKey` (integer quality), and the class exposes `sampleRateConverterQuality` and `sampleRateConverterAlgorithm` properties — [AVAudioConverter](https://developer.apple.com/documentation/avfaudio/avaudioconverter), [Sample rate conversion settings](https://developer.apple.com/documentation/avfaudio/sample-rate-conversion-settings).
- Older Core Audio list posts describe a "Mastering" complexity tier above "Normal" with a higher CPU cost — [coreaudio-api 2008](https://lists.apple.com/archives/coreaudio-api/2008/Jul/msg00153.html). Apple's TN3136 covers `AVAudioConverter` sample rate conversion (title only seen in search) — [Apple site updates](https://developer.apple.com/news/site-updates/?id=01112023a).

Spectral/LPC with vDSP:
- The Swift `vDSP` overlay (macOS 10.15+) has classes `FFT`, `FFT2D`, `DFT`, `DiscreteFourierTransform` and `DCT`, enums `WindowSequence`, `DCTTransformType`, `FourierTransformDirection` and `IntegrationRule`, and functions including `formWindow(usingSequence:result:isHalfWindow:)`, `convolve(_:withKernel:)`, `correlate(_:withKernel:)`, `downsample(_:decimationFactor:filter:)`, `linearInterpolate(values:atIndices:)`, `dot`, `sumOfSquares`, `rootMeanSquare`, `squareMagnitudes(DSPSplitComplex…)`, rectangular↔polar conversion and `formRamp` — [vDSP overlay docs](https://developer.apple.com/documentation/accelerate/vdsp) (symbol list extracted from the page). WWDC19 session 718 introduced this Swift overlay — [WWDC19 718](https://developer.apple.com/wwdc19/718).
- Accelerate has no dedicated LPC function. `vDSP_wiener` / `vDSP_wienerD` solve a symmetric Toeplitz system by the Wiener–Levinson recursion, which is the autocorrelation-method LPC normal equations — [vDSP_wiener](https://developer.apple.com/documentation/accelerate/vdsp_wiener), [vDSP_wienerD](https://developer.apple.com/documentation/accelerate/vdsp_wienerd). Levinson runs in O(n²), and the Durbin variant handles the autocorrelation case efficiently — [Wikipedia: Linear prediction](https://en.wikipedia.org/wiki/Linear_prediction).

Pitch tracking:
- Swift YIN implementations exist only in small apps: swiftstack/music (**Unlicense**), jsopdebeeck/guitar-tuner-ios (**Apache-2.0**), and several with no license. sphericalwave/PreciseTempermentKit (YIN + PSOLA pitch correction in Swift) has **no license** — [swiftstack/music](https://github.com/swiftstack/music), [guitar-tuner-ios](https://github.com/jsopdebeeck/guitar-tuner-ios), [PreciseTempermentKit](https://github.com/sphericalwave/PreciseTempermentKit).
- pYIN (Mauch & Dixon, ICASSP 2014) replaces YIN's single threshold with a distribution, producing several pitch candidates per frame that an HMM decodes. The Queen Mary Vamp plugin (c4dm/pyin) is **GPL-2.0-or-later** ("version 2 … or (at your option) any later version"), and its YIN code derives from TarsosDSP — [c4dm/pyin](https://github.com/c4dm/pyin), [soundsoftware README](https://code.soundsoftware.ac.uk/projects/pyin). librosa also implements pyin — [ISMIR 2022 LBD](https://archives.ismir.net/ismir2022/latebreaking/000003.pdf).

Epoch / pitch-mark detection:
- Zero-frequency filtering (ZFF) passes the differenced speech signal through a resonator with poles at 0 Hz, removes the trend, and takes positive zero crossings of the result as epochs (glottal closure instants) — [Govind et al., Interspeech 2011](https://www.isca-archive.org/interspeech_2011/govind11_interspeech.pdf).
- ZFF is unreliable on high-pass-filtered speech (a Hilbert-envelope variant addresses this). The plain IIR form is not stable, which motivated the zero-phase ZFR (ZP-ZFR). In one evaluation on disordered voices, zero-phase ZFF scored best (90.37% identification rate, 0.34 ms accuracy) — [arXiv 2407.18447](https://arxiv.org/abs/2407.18447v1); robust alternative ZFF by Gangamohan & Yegnanarayana — [Interspeech 2017](https://www.isca-archive.org/interspeech_2017/gangamohan17_interspeech.html).
- A Trinity College Dublin Interspeech 2011 paper on epoch detection also came up in search (I did not read it, and its authors and findings are unverified) — [TCD PDF](https://tcd.ie/slscs/assets/documents/postgraduate/clcs/papers/JP_JK_IS2011_epochs_camRead.pdf).

Reference-implementation licenses (for clean-room porting decisions):
- WORLD vocoder (mmorise/World, C++): LICENSE.txt is a BSD-style "Redistribution and use in source and binary forms…" license, copyright 2010 M. Morise. GitHub's API reports NOASSERTION — [LICENSE.txt](https://github.com/mmorise/World/blob/master/LICENSE.txt). WORLD contains the DIO/Harvest F0 estimators, CheapTrick spectral envelope and D4C aperiodicity, all permissive to port.

### Inferences
- Recommended pipeline per LJSpeech clip:
  1. `AVAudioFile` → Float32 buffer at 22,050 Hz. Peak/LUFS-normalize per clip.
  2. F0: YIN or a pYIN reimplementation (clean-room from the paper, not the GPL code), or a port of WORLD's Harvest (BSD-style) for robustness. 5 ms hop.
  3. Epochs: ZFF (zero-phase variant) constrained by the F0 track. These are the pitch marks for TD-PSOLA and the analysis instants for pitch-synchronous LPC.
  4. Spectral envelope: pitch-synchronous or 25 ms/5 ms LPC (order about 22–24 at 22 kHz) through autocorrelation (`vDSP.correlate` or FFT-based) plus `vDSP_wiener`/Levinson. Formant tracks come from LPC root-finding or peak-picking.
  5. Alignment: text → phonemes → segment boundaries (see gaps).
  6. Unit extraction: diphones (mid-phone to mid-phone) with epochs, or per-phone formant/F0/duration statistics that drive a Klatt-style rule synthesizer.
- `vDSP.Biquad` (a Swift overlay struct for cascaded biquads) is, to my knowledge, part of Accelerate and suits analysis pre-filtering. I did not see it in the extracted symbol list, so verify it.
- Use Double for LPC/Levinson. Float32 Levinson on high orders is numerically fragile (standard DSP practice; not sourced here).

### Gaps
- Forced alignment is the big missing piece. No pure-Swift, non-neural, permissively licensed forced aligner was found. The classic options (HTK-based aligners, Montreal Forced Aligner (Kaldi), Festvox's EHMM) are not Swift, and their licenses were not checked in this pass. A DTW alignment against a formant-synth rendering of the phoneme string is one deterministic Swift-only route, but I found no evaluation of it.
- No RAPT (Talkin) Swift port found. The RAPT reference (ESPS get_f0) license was not checked.
- The exact `AVAudioConverter` algorithm enum values (`AVSampleRateConverterAlgorithm_Mastering` etc.) were not pulled from Apple docs in this pass. The settings page lists only the keys.

## 4. Corpus and voice-bundle data formats; packaging

### Takeaway
LJSpeech is public domain (no attribution required), about 24 h, 13,100 clips at 22,050 Hz/16-bit mono, with normalized transcripts, which makes it an ideal source corpus. MBROLA voice databases are the classic diphone bundle format, but they are mostly non-commercial and should be avoided. Design our own compact versioned binary bundle (header, phone inventory, unit table, Int16/μ-law PCM pool, epoch arrays, prosody model) that is memory-mapped by the ausp extension and resides in its Resources.

### Cited Findings
- LJSpeech: 13,100 clips, total 23:55:17. Mono 16-bit PCM WAV at 22,050 Hz. A pipe-delimited metadata file with ID, transcription, and normalized transcription (numbers, ordinals, units and abbreviations expanded). Transcripts were matched to audio manually with a QA pass. Clips were segmented automatically on silences. "Public domain," attribution not required, citation requested — [LJ Speech Dataset](https://keithito.com/LJ-Speech-Dataset/). The audio is LibriVox 2016–17 recordings of seven non-fiction books published 1884–1964 — [TensorFlow Datasets](https://www.tensorflow.org/datasets/catalog/ljspeech).
- Mirrors label the license inconsistently: Hugging Face metadata says "unlicense," the audeering catalog says CC0-1.0 — [HF](https://huggingface.co/datasets/keithito/lj_speech), [audeering](https://audeering.github.io/audbcards/audb-public/ljspeech.html). The originator's page (public domain) is authoritative.
- MBROLA: the engine was open-sourced under **AGPL-3.0** in 2018. Voice databases carry separate, mostly non-commercial and non-military licenses. Some forbid sale or inclusion in sold products without the owner's permission. MBROLATOR (2019) builds databases from WAV under the same license — [Wikipedia](https://en.wikipedia.org/wiki/MBROLA), [Debian mbrola-us3 license](https://sources.debian.org/src/mbrola-us3/0.1+repack2-4/license.txt/).
- Precedent for a Swift package that ships lexicon and data as resources: Leokani G2P (Swift code **MIT**, lexicon/model/goldens **CC-BY-4.0**; about 10–11 MB of resources; a 570k-entry lexicon). Its README advises: "create the instance off the main thread at startup and keep it" — [leokani-g2p-swift README](https://github.com/Milliwatt-Labs/leokani-g2p-swift). It uses ONNX weights, so it is neural and excluded as a dependency.

### Inferences
- Bundle format proposal (`.voicebundle`, a directory inside the appex's Resources):
  - `manifest.json`: format version, voice ID, display name, language tags, sample rate, phone set, provenance (corpus, license, tool version, git hash).
  - `units.bin`: little-endian, 16-byte-aligned sections, each with a header and offsets: phone/diphone index (sorted keys → offset/length), a PCM pool (Int16, or 8-bit μ-law for size), an epoch array (UInt32 sample offsets per unit), and per-unit features (duration, F0 at the edges, energy, spectral edge vectors for join cost).
  - `prosody.bin`: duration and F0 rule or model parameters.
  - `lexicon.bin`: a compact trie/DAWG of word → phonemes (for example built from CMUdict, whose license must be checked) plus letter-to-sound rules as generated Swift source.
- Load with `Data(contentsOf:options: .alwaysMapped)` and read through `withUnsafeBytes`, with no parsing at startup, so a voice is ready in milliseconds. A diphone inventory for one English voice (about 1,500–2,000 diphones × ~0.1 s × 22,050 Hz × 2 bytes) is roughly 6–9 MB as Int16 and about half that as μ-law. This is an estimate, not a measurement.
- Keep data provenance and licensing in the manifest. Anything derived from LJSpeech is public domain. Anything derived from espeak-ng data is GPL and would contaminate an MIT release.

### Gaps
- CMUdict license and a permissive phoneme lexicon for the front end were not verified in this pass.
- No measured bundle sizes, mmap load times or Swift binary size for such an engine.

## 5. Existing Swift (or portable) implementations and licenses

### Takeaway
No serious pure-Swift Klatt, SAM, Pink Trombone, rsynth, eSpeak-rule, PSOLA voice, WORLD or LPC speech engine exists as of Dec 2026. Swift "speech synthesizer" repos either wrap AVSpeechSynthesizer or wrap C engines (eSpeak NG, RHVoice, DECtalk) that are GPL or unlicensed. Port from permissive references: klatt-syn (MIT, TS), tdklatt (MIT, Python), Neil Thapen's original Pink Trombone (MIT), and WORLD (BSD-style). Avoid deriving from GPL or unlicensed code.

### Cited Findings
- `gh search repos` for `klatt`, `pink trombone` and `software automatic mouth`, each with `language:swift`, returned zero repos (2026-12-07). The nearest hit was dclelland/HOWL, a simple AudioKit formant vowel synth with **no license** — [HOWL](https://github.com/dclelland/HOWL).
- chdh/klatt-syn: a TypeScript Klatt cascade/parallel synthesizer, **MIT** — [GitHub](https://github.com/chdh/klatt-syn). guestdaniel/tdklatt: Python, **MIT** — [GitHub](https://github.com/guestdaniel/tdklatt). rhdunn/klatt: C (klatt 3.04 derivative), **GPL-3.0** — [GitHub](https://github.com/rhdunn/klatt). Klatt 1980 paper — [PDF](https://www.fon.hum.uva.nl/david/ba_shs/2009/klatt-1980.pdf).
- SAM: s-macke/SAM (C) and discordier/sam (JS) both have **no license**. The original was 1982 commercial software — [s-macke/SAM](https://github.com/s-macke/SAM), [discordier/sam](https://github.com/discordier/sam), [Wikipedia](https://en.wikipedia.org/wiki/Software_Automatic_Mouth).
- Pink Trombone: Neil Thapen's original page carries "Copyright 2017 Neil Thapen" with MIT permission text (read from the page source) — [dood.al/pinktrombone](https://dood.al/pinktrombone/). zakaton/Pink-Trombone is **GPL-3.0** — [GitHub](https://github.com/zakaton/Pink-Trombone).
- espeak-ng is **GPL-3.0** — [GitHub](https://github.com/espeak-ng/espeak-ng). RHVoice-spm is **GPL-2.0** — [GitHub](https://github.com/IhorShevchuk/RHVoice-spm). masonasons/DECTalkApple (a Swift ausp wrapper around a separately built DECtalk engine) has **no license** — [GitHub](https://github.com/masonasons/DECTalkApple).
- AudioKit is **MIT**, but its DSP is C/C++ in SoundpipeAudioKit and AudioKitEX (both **MIT**) — [AudioKit](https://github.com/AudioKit/AudioKit), [SoundpipeAudioKit](https://github.com/AudioKit/SoundpipeAudioKit), [AudioKitEX](https://github.com/AudioKit/AudioKitEX).
- CastorLogic/SignalKit (**MIT**) is a pure-Swift plus vDSP DSP library from a shipping macOS app (EQ, compressor, limiter, LUFS, lock-free ring buffer). It claims zero heap allocations in the processing path and about 38 µs per 512 frames at 48 kHz on an M4 Max — [Swift Forums](https://forums.swift.org/t/real-time-audio-dsp-in-pure-swift-no-c-needed/85101).
- Support libraries: swift-numerics **Apache-2.0**, swift-collections **Apache-2.0** — [swift-numerics](https://github.com/apple/swift-numerics), [swift-collections](https://github.com/apple/swift-collections). RTSanStandaloneSwift **Apache-2.0** — [GitHub](https://github.com/realtime-sanitizer/RTSanStandaloneSwift).

### Inferences
- Keep a written clean-room record. Use GPL and unlicensed engines (DECtalk, espeak-ng, SAM) only as black-box listening references.
- A DECtalk-wrapping ausp project already exists (DECTalkApple), which shows the extension path works for a formant engine. Its code is unlicensed and must not be copied.

### Gaps
- rsynth's provenance and license were not verified. No Swift LPC, PSOLA or WSOLA library worth adopting was found.

## 6. Swift DSP performance and real-time considerations (Apple-only)

### Takeaway
On Apple Silicon, autovectorized plain-Swift loops match vDSP for simple element-wise work. vDSP wins on complex kernels and in debug builds, and it is now the preferred route since Linux is out of scope. Formant resonators are recursive IIR filters that won't vectorize across time, so write those as tight scalar or SIMD-lane Swift over unsafe buffers. Speech AUs render offline per the local skill, which relaxes hard real-time rules. Still keep the render block allocation-free and check it with RealtimeSanitizer.

### Cited Findings
- M4 measurements: plain Swift 1.659 s vs vDSP 1.645 s vs BLAS daxpy 1.594 s (800M doubles). David Smith found the Swift loop autovectorized and unrolled 2×. Steve Canon warned that large-array benchmarks measure memory bandwidth. vDSP stays fast in debug builds — [Swift Forums](https://forums.swift.org/t/performance-of-accelerate-framework-vs-swift-on-apple-silicon/80919).
- `-Ounchecked` made an `UnsafeBufferPointer<Float>` loop unroll like `[Float]` (SR-9809) — [bug](https://bugs.swift.org/browse/SR-9809). Overflow checks have been blamed for slow Swift loops — [swift-users 2016](https://lists.swift.org/pipermail/swift-users/Week-of-Mon-20161010/003630.html). See also WMO/`final` guidance — [OptimizationTips](https://github.com/apple/swift/blob/main/docs/OptimizationTips.rst).
- InlineArray (SE-0453) and Span (SE-0447) remove heap and ARC overhead — [SE-0453 acceptance](https://forums.swift.org/t/accepted-with-modifications-se-0453-inlinearray-formerly-vector-a-fixed-size-array/77678), [WWDC25 312](https://developer.apple.com/videos/play/wwdc2025/312/). A 2026 pitch reports that InlineArray's subscript copied the whole array, with indexing `.span` as the workaround — [Swift Forums](https://forums.swift.org/t/pitch-modernize-imported-c-arrays/88633).
- Static checks: `@_noLocks` / `@_noAllocation` with `-experimental-performance-annotations` are underscored and experimental. Lazy globals take a lock. `Atomic` can trip them — [Performance annotations](https://forums.swift.org/t/performance-annotations/54441), [Atomic issue](https://forums.swift.org/t/atomic-with-nolocks-can-cause-metadata-allocation-or-locks/69956).
- Dynamic check: RTSanStandaloneSwift provides an `@NonBlocking` macro (DEBUG by default), `RealtimeSanitizer.ensureInitialized()` and `RTSAN_OPTIONS`. It catches `swift_allocObject` → `malloc` — [README](https://github.com/realtime-sanitizer/RTSanStandaloneSwift), [announcement](https://forums.swift.org/t/introducing-realtimesanitizer-for-swift/78898). It has caught a copy-on-write lock in array mutation — [Infinum](https://infinum.com/?p=19264889).

### Inferences
- Run the formant bank as `SIMD8<Float>`, one resonator per lane, for the parallel branch, and keep the cascade scalar. Use vDSP for windowing, FFTs, gain ramps (`formRamp`) and crossfades in concatenation.
- The render block should only copy from a ring buffer. Capture the DSP state through `Unmanaged`/`unowned(unsafe)` so no retain/release happens per callback, and keep `@NonBlocking` on it in tests.

### Gaps
- No Swift IIR resonator vs C benchmark found. Measure in-project with a swift-testing perf test, per the project's measure-first rule.

## 7. Determinism on Apple Silicon (short)

### Takeaway
Same binary on Apple Silicon gives identical output if the engine avoids unseeded randomness, hash-order dependence and threading races. Swift does not auto-contract `a*b+c` into FMA (use `addingProduct` when fusion is intended). Golden tests should SHA-256 the rendered PCM per stage. vDSP results can change across OS updates, since Accelerate is tuned per chip, so goldens can use exact hashes within one OS build and an SNR tolerance across OS versions.

### Cited Findings
- Swift has no FP-contraction flag. `x*y+z` stays separate multiply and add while `addingProduct` emits FMA — [Swift Forums](https://forums.swift.org/t/can-the-compiler-optimize-into-fma-instructions/39217); `addingProduct` is IEEE fused — [Apple docs](https://developer.apple.com/documentation/swift/float/addingproduct(_:_:)); one ARM64 observation of separate FMUL/FADD — [Eclectic Light](https://eclecticlight.co/2021/07/19/are-there-flaws-in-some-arm64-instructions/).
- Accelerate "can be tuned per chip, so new hardware benefits without code changes" (thread consensus) — [Swift Forums](https://forums.swift.org/t/performance-of-accelerate-framework-vs-swift-on-apple-silicon/80919).
- Golden precedent: Leokani's Swift port "reproduces every output in goldens.json exactly" — [README](https://github.com/Milliwatt-Labs/leokani-g2p-swift).

### Inferences
- Use a seeded Swift PRNG (PCG/xorshift) for noise sources. Never let `Dictionary`/`Set` iteration order reach output, since Swift hashing is per-process seeded. Render single-threaded per utterance.
- Golden tests: `@Test(arguments:)` over a sentence corpus. Check per-stage goldens (normalized text, phonemes, durations/F0, parameter frames, PCM hash). On mismatch, write the new WAV to scratch and report max-abs-diff and SNR. Prove each golden test catches its bug by breaking the code and watching it go red.

### Gaps
- I did not verify whether vDSP output actually changes between macOS releases on the same chip.

## 8. Far-future pointer: neural emulation/distillation of the DSP synth (brief)

### Takeaway
Differentiable formant and DDSP prior art exists if the project later wants a network to emulate the deterministic engine.

### Cited Findings
- HiFi-Glot is neural formant synthesis: a neural glottal-excitation vocoder followed by differentiable resonant filters. It reports more precise formant control and higher naturalness than standard formant synthesizers — [arXiv 2409.14823](https://arxiv.org/abs/2409.14823).
- A DDSP articulatory vocoder (harmonic plus noise, driven by EMA, F0 and loudness) is 4.9× faster than its baseline on CPU with 0.4M parameters — [arXiv 2409.02451](https://arxiv.org/abs/2409.02451). An ultra-lightweight DDSP vocoder trains jointly with an acoustic model — [arXiv 2401.10460](https://arxiv.org/abs/2401.10460).

### Inferences
- A deterministic engine with stage goldens yields unlimited perfectly labelled (parameter frames → PCM) training pairs for distillation later.

### Gaps
- The original DDSP paper (Engel et al. 2020) was not surveyed.
