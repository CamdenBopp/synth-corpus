# Reference implementations

Licenses read from the GitHub API and each repo's own license files, 2026-12-07.

## CHIMERA (jamesondh/chimera-vocal-synth)

- License: MIT. Rust engine compiled to WebAssembly, also runs natively. Active (pushed 2026-12-06).
- What it is: a physical-modeling voice. Lungs, vocal folds, a branched vocal
  tract, lips and nose are simulated; no samples, no neural audio. Its stated
  goals include "deterministic, real-time-safe engine" and MIT, which match ours.
- Worth porting or studying:
  - The English front end: CMUdict plus a letter-to-sound fallback, turned into
    gestures and prosody (a gestural score). MIT, so usable directly as a reference.
  - The glottis model (pressure-coupled) and the branched airway with nasal coupling.
  - Its language front-end design doc (`docs/language-front-ends.md`).
- Fit with our direction: an articulatory renderer is a third option beside unit
  selection and formant. Its value for us is the front end and the source model,
  and as a renderer that could be fitted to a corpus speaker (see ctract).

## ctract (smulelabs/ctract)

- License: MIT, plus CHIMERA's MIT notice (`LICENSE-CHIMERA`). Python + PyTorch.
- What it is: an inverse articulatory solver. A differentiable port of CHIMERA,
  pinned to a specific commit, that fits articulator, anatomy and voice-source
  controls to a target sound by gradient descent.
- No neural network is involved: PyTorch is used for automatic differentiation of
  the physical equations, and the output is a set of articulator trajectories.
  The fitted parameters then drive the deterministic engine.
- Fit with our direction: an offline analysis tool, the articulatory version of
  fitting Klatt parameters to recordings. It could turn LJSpeech phones into
  articulator targets. It is Python, so it would be an external build-time tool
  (like Montreal Forced Aligner), or ported to Swift later.

## sndkit tract (paulbatchelor.github.io/sndkit/tract)

- License: the literate `.org` sources are CC0; the tangled C is dual
  Unlicense / MIT. Repo PaulBatchelor/sndkit, ANSI C.
- What it is: a compact vocal-tract waveguide in the Pink Trombone lineage
  (Neil Thapen's original is MIT), written as literate code with the reasoning
  next to each step.
- Fit with our direction: the smallest, best-explained articulatory core to port
  to Swift as a first experiment, and a clean license (CC0 sources) with no
  attribution burden.

## Whisper as an offline listener

Full notes: research_notes/Whisper interpretability for synthesis/whisper_interp.md.

- Reversing Whisper into a generator is not supported by the evidence. Whisper
  interpretability so far finds phone, word and noise features by ranking real
  clips; none is expressed in Hz, ms or dB, and pushing a phone feature did not
  give a clean sound swap (arXiv 2605.12225). Inverting recognizers without a
  speech prior gives barely intelligible noise (Chorowski et al., ICASSP 2018).
- What works: a constrained synthesizer fitted against recognizer features.
  Lavechin & Hueber (EMNLP 2025) fitted an articulatory synth to wav2vec 2.0
  middle-layer features, about 15% WER at layer 7.
- Plan: Whisper (MIT code and weights) plus an SSL model as offline judges.
  Score WER and per-phone middle-layer distance, fit synthesizer parameters
  without gradients, freeze the result into tables. Add explicit F0 and duration
  terms: WER-only optimisation flattens prosody (arXiv 2509.18531).
- Tooling: AudioSAE (MIT, Whisper small/large-v3 and HuBERT SAEs), FREUD (MIT),
  whisper.cpp / WhisperKit (MIT). On the M2, tiny to small can be backpropagated
  through; large-v3 forward passes fit (estimates, not measured).
