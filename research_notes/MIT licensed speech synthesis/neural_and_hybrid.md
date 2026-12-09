# Deterministic (non-neural) techniques for natural speech synthesis, with a short neural benchmark reference

Scope note: this thread started on neural TTS and was repivoted mid-task (user scope change: engine must be purely deterministic, no NNs, no learned G2P). Search budget was largely spent before the pivot, so the deterministic sections rest on fewer fetched sources than the neural reference section. Classic papers I know of but did not fetch this session are listed under Gaps with DOIs, clearly marked as unverified, so the writer can cite them only after checking. All GitHub licenses below were read on 2026-12-07 via the GitHub API (`gh api repos/<repo>` → `license.spdx_id`) or by reading the LICENSE/COPYING file directly.

## Glottal source models, aspiration/frication noise, jitter/shimmer

### Takeaway
The Liljencrants-Fant (LF) model, parameterized by a single Rd voice-quality value, is the standard deterministic voice source and is the cheapest big step up from the impulse/Rosenberg-style source in eSpeak-class formant synths. It has known limits (extreme voices, aliasing, compute cost), and there is no fetched listening-test evidence isolating LF+jitter/shimmer as a naturalness gain. No permissively licensed, maintained LF library turned up. The one modern library found (svara, Rust) is GPL-3.0-only, so an MIT engine has to implement LF itself from the papers.

### Cited Findings
- svara (Rust crate) implements an LF pulse source parameterized by Rd ("a single voice-quality dimension from pressed to breathy") plus jitter, shimmer, breathiness and vibrato parameters; docs call LF "the standard in speech science". — [svara 2.0.0 glottal.rs](https://docs.rs/crate/svara/2.0.0/source/src/glottal.rs)
- svara license: `GPL-3.0-only` (crates.io API, max_version 2.0.0, repo github.com/MacCracken/svara). Not usable in an MIT engine. — [crates.io svara](https://crates.io/crates/svara)
- Aalto researchers published antialiased LF implementations (MATLAB) and revised an earlier antialiased Fant-Liljencrants implementation. Aliasing of the abrupt LF closure is a real implementation concern at typical TTS sample rates. — [arXiv:1702.06724](https://arxiv.org/pdf/1702.06724)
- Alku's group (OPENGLOT) found the LF model "does not necessarily model the actual glottal source behavior, especially extreme voices", and its piecewise-exponential form is computationally heavier. — [OPENGLOT, Speech Communication](https://acris.aalto.fi/ws/portalfiles/portal/31671883/ELEC_Alku_OPENGLOT_Speech_Communications.pdf)
- A 2021 JASA paper on glottal-flow models describes LF as the most widely used model in speech analysis and synthesis despite its computational complexity. — [JASA GF models 2021 (HAL)](https://hal.archives-ouvertes.fr/hal-03322875/file/JASA-GF-models-2021-1273_1.pdf)
- Kreiman et al. describe an integrated open-source analysis/synthesis voice-quality package built on source-filter theory, with LF as one source option. — [Kreiman et al. 2010 (UCLA)](https://www.uclahealth.org/sites/default/files/documents/2010%20Kreiman%20Integrated%20software%20for%20analysis%20and%20synthesis%20of%20voice%20quality.pdf)
- A DCU paper on LF parameter estimation says, citing prior work, that an accurate glottal source model can improve synthetic-speech naturalness. This is a citation-level claim, not a new listening test. — [DCU LF estimation paper](https://doras.dcu.ie/25789/1/01.pdf)
- Klatt & Klatt (1990) is the reference for the KLGLOTT88 source and voice-quality (breathy/creaky, aspiration noise) analysis and synthesis in the Klatt framework. — [Klatt & Klatt 1990, JASA (PDF)](https://www.fon.hum.uva.nl/david/ma_ssp/doc/Klatt-1990-JAS000820.pdf)
- HiFi-Glot (2024; v2 Feb 2026) applies differentiable resonant filters to a glottal waveform. It is neural, but it confirms that the explicit "glottal source → resonant formant filters" decomposition remains the controllable path in current research. — [arXiv:2409.14823](https://arxiv.org/html/2409.14823)

### Inferences
- For an MIT engine: implement Rd-parameterized LF (Fant's Rd → Ra/Rk/Rg regression), with antialiasing (band-limited or oversampled pulse generation per arXiv:1702.06724). Keep KLGLOTT88 as the cheap fallback. Pitch-synchronous aspiration noise (amplitude-modulated by the glottal flow) and small deterministic-seeded jitter/shimmer are the usual levers for "breathy, alive" quality. Deterministic means a fixed PRNG seed per utterance, so output is bit-reproducible.
- Rd gives a single prosody-coupled knob (more pressed on stressed or accented syllables, breathier at phrase ends). That fits a rule-based prosody generator well.

### Gaps
- No fetched listening test isolates the MOS gain of LF vs. impulse/KLGLOTT88 sources, or of jitter/shimmer, inside a rule-driven TTS. Not found in the budget.
- Unverified classic references (not fetched this session, verify before citing): Rosenberg 1971 glottal pulse shapes, JASA 49(2B):583, doi:10.1121/1.1912389; Fant, Liljencrants & Lin 1985, STL-QPSR 4/1985 (LF model); Fant 1995 Rd parameter, STL-QPSR 36(2-3).
- GlottHMM / GlottDNN-style inverse filtering (IAIF) used offline to derive deterministic source tables: no fetched source this session. COVAREP (`covarep/covarep`) has IAIF code, but GitHub reports its license as `NOASSERTION` (mixed). It must be read file-by-file before reuse.

## Sinusoidal, harmonic-plus-noise and WORLD-style deterministic vocoding

### Takeaway
HNM (Stylianou) and sinusoidal (McAulay-Quatieri) models are the deterministic way to get recorded-speech quality from parameters. WORLD is the strongest permissively licensed analysis/synthesis toolkit available (BSD-3-Clause-style, C++, with a real-time synthesis mode). Together with SPTK (Apache-2.0) it can turn recordings into parameter tables offline, and WORLD's synthesizer can run at runtime with no neural network. The trade-off against a Klatt synth: higher naturalness from measured spectra, but formant-level control is indirect.

### Cited Findings
- Stylianou's HNM decomposes speech into a time-varying harmonic part plus a modulated noise part, and was applied to concatenative TTS. Synthesis is based on pitch-synchronous processing during the glottal open phase. — [Stylianou 2001, HNM for concatenative TTS (PDF)](https://ee.columbia.edu/~dpwe/classes/e6820-2007-05/papers/Styl01-hnm.pdf); [EPFL record](https://infoscience.epfl.ch/record/83295/)
- Stylianou (ICASSP 2000) compared four ways to reduce HNM synthesis cost: direct, IFFT, recurrence relations, delayed multi-resampled cosines. — [Nokia Bell Labs publication page](https://www.nokia.com/bell-labs/publications-and-media/publications/on-the-implementation-of-the-harmonic-plus-noise-model-for-concatenative-speech-synthesis)
- Pantazis & Stylianou (ICASSP 2008) addressed HNM noise-modeling artifacts. — [ImprovNoiseModeling ICASSP08](https://www.csd.uoc.gr/~hannover/LabsiteDraft/MMILab_files/ImprovNoiseModeling_icassp08.pdf)
- libllsm (Rocaloid) is an "extended Harmonic + Noise Model with turbulent noise modeling, shape-invariant phase preservation". The search result lists it under the UIUC (NCSA) license, but the GitHub API returned no SPDX ID. Unconfirmed. — [libllsm](https://github.com/Rocaloid/libllsm)
- WORLD (mmorise/World): DIO/Harvest F0, CheapTrick spectral envelope, D4C aperiodicity, synthesis, plus a real-time / sequential synthesis function. The LICENSE.txt is a "Copyright (c) 2010 M. Morise, All rights reserved" BSD-style text with source/binary-retention clauses. GitHub API reports `NOASSERTION`. It reads as BSD-3-Clause ("modified BSD"), but only the first clauses were read. Repo active (last push 2026-10-09). — [mmorise/World](https://github.com/mmorise/World); [LICENSE.txt](https://raw.githubusercontent.com/mmorise/World/master/LICENSE.txt)
- pyworld (Python wrapper for WORLD): `MIT`. — [JeremyCCHsu/Python-Wrapper-for-World-Vocoder](https://github.com/JeremyCCHsu/Python-Wrapper-for-World-Vocoder)
- SPTK (sp-nitech/SPTK, SPTK 4): `Apache-2.0`. It wraps WORLD components and provides mel-cepstral/LPC analysis and synthesis filters (MLSA). — [sp-nitech/SPTK](https://github.com/sp-nitech/SPTK)
- REAPER (Google pitch/epoch tracker, useful for pitch-synchronous analysis): `Apache-2.0`, but archived. — [google/REAPER](https://github.com/google/REAPER)
- DDSP (magenta/ddsp, harmonic+filtered-noise differentiable synthesizer): `Apache-2.0`. The synthesizer itself is deterministic DSP. Only the parameter predictor is neural. — [magenta/ddsp](https://github.com/magenta/ddsp)
- LPCNet (xiph/LPCNet, mirrored at mozilla/LPCNet): `BSD-3-Clause`. Neural (an RNN excitation model on top of LPC), so it is out of scope for runtime. Its LPC front end is deterministic. — [xiph/LPCNet](https://github.com/xiph/LPCNet)
- The NSF neural source-filter models (Wang & Yamagishi) are neural, but use a deterministic sine-based excitation source; code `BSD-3-Clause`. — [arXiv:1904.12088](https://arxiv.org/pdf/1904.12088); [nii-yamagishilab/project-NN-Pytorch-scripts](https://github.com/nii-yamagishilab/project-NN-Pytorch-scripts)

### Inferences
- Two deterministic architectures are viable. (a) Klatt/LF formant synth with rule- or table-driven parameters: maximal control and robustness at 4x rates, lower naturalness. (b) WORLD/HNM synthesis driven by per-phone spectral-envelope tables measured from a permissively licensed recording (diphone-like, but parametric so pitch and duration modify cleanly): higher naturalness, more memory, weaker formant-level control. A hybrid, with Klatt-style formant targets rendered through a harmonic+noise synthesizer whose envelope is built from formant resonances, gets both. This is essentially the "neural formant synthesis" idea minus the network.
- WORLD's BSD license is MIT-compatible (attribution clause in binaries).

### Gaps
- Unverified classic reference (verify before citing): McAulay & Quatieri 1986, "Speech analysis/synthesis based on a sinusoidal representation", IEEE TASSP 34(4):744-754, doi:10.1109/TASSP.1986.1164910.
- No measured CPU cost of WORLD synthesis at 4x rate or its first-audio latency was found this session.
- libllsm's exact license is unconfirmed (API returned no SPDX).

## Data-driven but deterministic rule extraction (formant tracks, analysis-by-synthesis Klatt fitting, parameter tables)

### Takeaway
Fitting Klatt parameters to real recordings by analysis-by-synthesis is an established but niche line of work: GA search, parallel-branch copy synthesis, nonlinear formant estimation. The parallel formant branch is preferred for copy synthesis because each formant's amplitude and bandwidth can be set independently. The output is a static table, so the runtime stays fully deterministic.

### Cited Findings
- newGASpeech (2015) estimates Klatt synthesizer inputs by genetic-algorithm analysis-by-synthesis. The authors call WinSnoori the only free tool they knew of for automatic Klatt-input estimation for copy synthesis. — [Springer JBCS 2015](https://link.springer.com/article/10.1186/s13173-015-0037-9)
- Badin & Murillo (ICPhS 1983) first fit energy, F0 and formant frequencies, then refined the remaining parameters, using a Klatt-derived parallel synthesizer. — [ICPhS 1983 p10.2](https://www.coli.uni-saarland.de/Phonetics/icphs/ICPhS1983/p10.2_221.pdf)
- Laprie & Bonneau (ICSLP 2002) did copy synthesis through the Klatt parallel branch, with formant-amplitude control, implemented in Snorri. A 2007 follow-up added automatic formant tracking and amplitude adjustment and notes that "few automatic copy-synthesis algorithms exist". — [ISCA ICSLP 2002](https://www.isca-archive.org/icslp_2002/laprie02b_icslp.html); [2007 follow-up (core.ac.uk)](https://core.ac.uk/download/50354924.pdf)
- Holmes & Holmes are cited for showing the parallel architecture suits copy synthesis, because resonator amplitudes and bandwidths are independently adjustable. — [core.ac.uk 50354924](https://core.ac.uk/download/50354924.pdf)
- MIT 6.542J lab: parameters that can't be measured directly (e.g., bandwidths) are set by theory, then trial and error. — [MIT OCW 6.542J lab](https://ocw.mit.edu/courses/6-542j-laboratory-on-the-physiology-acoustics-and-perception-of-speech-fall-2005/62305a5f4b1fbf972a9c7c2f1c17c8d6_fa01lab13.pdf)
- Klatt 1980 is the synthesizer reference (cascade/parallel, ~39 parameters, 5 ms frames). — [Klatt 1980 (PDF)](https://www.fon.hum.uva.nl/david/ba_shs/2009/klatt-1980.pdf)
- Analysis tools for building tables: Praat (GPL-3.0; GitHub API returned no SPDX, but Praat is distributed under GPL) and Parselmouth (`GPL-3.0`) are fine as offline build tools whose outputs (numeric tables) are not derivative code. They cannot be linked into an MIT runtime. WORLD (BSD-style), pyworld (`MIT`), SPTK (`Apache-2.0`) and REAPER (`Apache-2.0`) are permissive alternatives. — [YannickJadoul/Parselmouth](https://github.com/YannickJadoul/Parselmouth); [praat/praat](https://github.com/praat/praat)

### Inferences
- Pipeline for an MIT engine: record or choose a permissively licensed single-speaker corpus → force-align (an offline tool; licensing of the aligner doesn't propagate to tables) → per-phone and per-diphone-context formant/bandwidth/amplitude targets via LPC or WORLD + formant tracking → refine with analysis-by-synthesis against the engine's own Klatt/LF synth (minimize spectral distance, GA or gradient-free search) → ship the numeric tables. The runtime is deterministic. Whether learned-offline numeric tables count as "learned" under the user's constraint is worth flagging. They are measurements, not a model, but the writer should note the line.
- The corpus license matters even for tables. Use CC0/public-domain or self-recorded audio (e.g., LJSpeech is public domain; not verified this session).

### Gaps
- No open-source, permissively licensed Klatt analysis-by-synthesis fitter was confirmed. WinSnoori and Snorri licenses were not checked.

## Coarticulation models (Öhman, locus equations, Holmes-Mattingly-Shearme)

### Takeaway
I fetched no sources for this question; the budget ran out after the pivot. The classic models are well established and are the standard deterministic way to make formant transitions sound non-robotic. They need direct citation checks.

### Cited Findings
- Klatt-style cascade/parallel synthesizers are driven by parameter tracks at 5 ms resolution. Coarticulation is therefore a matter of how target-to-target transitions are generated. — [Klatt 1980 (PDF)](https://www.fon.hum.uva.nl/david/ba_shs/2009/klatt-1980.pdf)
- The Oxford phonetics lab documents the Klatt structure that rule systems drive. — [Structure of the Klatt formant synthesizer (Oxford)](https://www.phon.ox.ac.uk/klatt_structure)

### Inferences
- Standard deterministic design, from domain knowledge (verify): Holmes-Mattingly-Shearme 1964 rules give each phone a target per parameter, a "rank" deciding which phone dominates a boundary, and fixed internal/external transition durations. Öhman's 1966 VCV model treats consonant gestures as superimposed on a continuous vowel-to-vowel diphthongal trajectory, so stop transitions depend on both flanking vowels. Locus equations (F2 onset = k·F2 vowel + c, per place of articulation; Lindblom 1963, Sussman et al. 1991) give a two-number-per-place rule for CV F2 onsets that can be fit from recordings by linear regression. That is deterministic data-driven rule extraction.

### Gaps
- Unverified references (not fetched; verify): Öhman 1966, "Coarticulation in VCV utterances", JASA 39(1):151-168, doi:10.1121/1.1909864; Holmes, Mattingly & Shearme 1964, "Speech synthesis by rule", Language and Speech 7(3):127-143, doi:10.1177/002383096400700301; Sussman, McCaffrey & Matthews 1991, locus equations, JASA 90(3):1309, doi:10.1121/1.401923; Klatt 1987 review "Review of text-to-speech conversion for English", JASA 82(3):737, doi:10.1121/1.395275.

## Deterministic prosody generators

### Takeaway
Not researched with fetched sources this session. The candidate families: Klatt/MITalk duration rules, Fujisaki command-response F0, Pierrehumbert/ToBI target-interpolation, and MOMEL/INTSINT stylization fit to recordings. Of the rule-based options found, only DECtalk-era rules are known to work for screen-reader use. The DECtalk source on GitHub has no clear license (see the license table).

### Cited Findings
- The DECtalk source on GitHub (dectalk/dectalk) was shared by its original developer, the late Edward Bruckert, on the DECtalk mailing list in 2015, with more code added in 2022. The README gives provenance but no license; GitHub reports `NOASSERTION`. It cannot be treated as open source, and copying its prosody rules into MIT code is a legal risk. — [dectalk/dectalk README](https://github.com/dectalk/dectalk)
- Festival (`NOASSERTION` on GitHub; COPYING is a permissive X11/MIT-style "permission is hereby granted… to use, copy, modify, merge, publish, distribute, sublicense, and/or sell" license with notice-retention, modification-marking and non-endorsement clauses) and Flite (same CMU style, "core code to BSD-like copyright… GPL code only included as part of the build process") contain deterministic CART-free rule-based and table-based duration/intonation modules that could be reused or ported under a permissive license. — [festvox/festival COPYING](https://raw.githubusercontent.com/festvox/festival/master/COPYING); [festvox/flite COPYING](https://raw.githubusercontent.com/festvox/flite/master/COPYING)

### Inferences
- Flite/Festival's license is MIT-compatible but not MIT. It adds "modifications must be clearly marked" and author-name-retention clauses, so ported code carries those notices. Note that Flite's default intonation and duration models are partly CART trees trained on data (decision trees, not NNs, and deterministic at runtime). Whether those count as "learned" under the user's constraint needs a decision.

### Gaps
- No fetched sources on Fujisaki, Pierrehumbert/ToBI, MOMEL/INTSINT, or the Klatt duration rules. Treat this section as a pointer list.

## Fast speech (2x-4x), robustness, and what blind users value

### Takeaway
The evidence base is small but consistent: formant synthesis holds intelligibility at very high rates better than diphone concatenation, and a blind expert listener understood formant speech up to about 22 syllables/s. The case for a deterministic formant engine for screen readers is strongest exactly here. No fetched forum evidence documents specific neural-voice complaints at high rates. The indirect evidence is that drivers emulate eSpeak's rate curve and that first-utterance load latency is the visible cost.

### Cited Findings
- Trouvain 2007 pilot (2 blind and 9 sighted students): diphone synthesis was less intelligible than formant synthesis for both groups at rates above 7.5 syllables/s. — [Trouvain (Saarland)](https://publikationen.sulb.uni-saarland.de/bitstream/20.500.11880/23553/1/Trouvain.pdf)
- Moos & Trouvain 2008, single blind listener, German: good comprehension up to about 22 syllables/s with formant synthesis, almost none from about 32 syllables/s. — [Moos & Trouvain 2008](https://www.coli.uni-saarland.de/~trouvain/moos_trouvain_2008.pdf)
- Stent et al. 2011 (early-onset blind listeners, 4 systems incl. formant and unit selection): rate had a significant effect on intelligibility; synthesizer type only trended toward significance. — [ASSETS 2011](https://assets11.sigaccess.org/57.html)
- Valentini-Botinhao et al. 2014 review: prior work found unit-selection systems more intelligible across rates, but those comparisons were confounded by different speakers and time-compression methods. This contradicts the Trouvain pilot direction, and both are small. — [salb IS14 (CSTR)](https://www.cstr.ed.ac.uk/downloads/publications/2014/salb_IS14.pdf)
- Moers et al.: fast-speech-specific unit-selection inventories ("phoxsy" units) significantly improved intelligibility of fast synthetic speech. Recording or deriving fast-speech-specific targets beats time-compressing normal-rate units. — [Moers et al. SSW7](https://www.coli.uni-saarland.de/~moebius/documents/moers_etal_ssw7.pdf)
- sd-piper (Piper driver for speech-dispatcher/Orca) maps Piper to an eSpeak-style rate curve: MIN 0.5x, NORMAL 1x, MAX 4.5x. Piper models (~60 MB medium) load lazily on first use, so the first utterance is slow. — [churst90/sd-piper](https://github.com/churst90/sd-piper)
- NVDA list: one eSpeak user says it can go faster but adds stress past a point; another notes users with hearing loss as well as sight loss often use lower rates. — [nvda@groups.io thread](https://nvda.groups.io/g/nvda/topic/nvda_reading_speed/95936754)
- NVDA Sonata (Piper) add-on announcement thread, late 2024. — [nvda@groups.io Sonata thread](https://nvda.groups.io/g/nvda/message/121198)

### Inferences
- Design for rate as a first-class parameter, not post-hoc time compression. Rate-dependent rules (shorter steady states, stronger vowel reduction, preserved consonant transitions and bursts) follow the Moers finding that fast-specific units beat compressed ones. Deterministic engines also cannot hallucinate or skip words, which is a structural robustness advantage over autoregressive neural TTS.

### Gaps
- No fetched AppleVis/NVDA post that names specific neural-voice failures (word skipping, latency spikes, prosody drift at 4x). Would need a targeted forum crawl.

## Implementation license table (SPDX, read 2026-12-07)

### Takeaway
For a deterministic MIT engine, the safe permissive building blocks are WORLD (BSD-3-Clause-style), pyworld (MIT), SPTK 4 (Apache-2.0), REAPER (Apache-2.0, archived), klatt-syn (MIT, TypeScript), tdklatt (MIT, Python) and xkl (MIT). Festival and Flite are permissive with notice clauses. Avoid linking eSpeak NG, rhdunn/klatt, svara, MBROLA, Praat/Parselmouth, VocalTractLab, Pink Trombone (all GPL/AGPL) and DECtalk (no license).

### Cited Findings
All via `gh api repos/<repo>` unless noted. Format: repo — SPDX — notes.
- chdh/klatt-syn — `MIT` — TypeScript Klatt 1980 implementation (2019, Christian d'Heureuse). [GitHub](https://github.com/chdh/klatt-syn)
- guestdaniel/tdklatt — `MIT` — Python Klatt, last push 2018-05-06 (stale). [GitHub](https://github.com/guestdaniel/tdklatt)
- lucadn/xkl — `MIT` per GitHub API (last push 2026-12-01). This contradicts a search snippet calling it GPL-2.0, so check the LICENSE file and history (a possible relicense). [GitHub](https://github.com/lucadn/xkl)
- rhdunn/klatt — `GPL-3.0` — modernized Klatt 3.04 C. [GitHub](https://github.com/rhdunn/klatt)
- espeak-ng/espeak-ng — `GPL-3.0` — contains its own Klatt and formant engines. [GitHub](https://github.com/espeak-ng/espeak-ng)
- mmorise/World — `NOASSERTION` (LICENSE.txt is BSD-style, "modified BSD"). [LICENSE.txt](https://raw.githubusercontent.com/mmorise/World/master/LICENSE.txt)
- JeremyCCHsu/Python-Wrapper-for-World-Vocoder — `MIT`. [GitHub](https://github.com/JeremyCCHsu/Python-Wrapper-for-World-Vocoder)
- tuanad121/Python-WORLD — `NOASSERTION`. [GitHub](https://github.com/tuanad121/Python-WORLD)
- sp-nitech/SPTK — `Apache-2.0`. [GitHub](https://github.com/sp-nitech/SPTK)
- r9y9/pysptk — `NOASSERTION` (LICENSE file not at the expected path). [GitHub](https://github.com/r9y9/pysptk)
- google/REAPER — `Apache-2.0`, archived. [GitHub](https://github.com/google/REAPER)
- magenta/ddsp — `Apache-2.0`. [GitHub](https://github.com/magenta/ddsp)
- numediart/MBROLA — `AGPL-3.0` (voices are separate). [GitHub](https://github.com/numediart/MBROLA)
- festvox/festival — `NOASSERTION`; COPYING is X11/MIT-style with mark-modifications and keep-author-names clauses. [COPYING](https://raw.githubusercontent.com/festvox/festival/master/COPYING)
- festvox/flite — `NOASSERTION`; COPYING says the core is BSD-like (same CMU terms), with GPL only in build tooling. [COPYING](https://raw.githubusercontent.com/festvox/flite/master/COPYING)
- dectalk/dectalk — `NOASSERTION`, no license in README (provenance: developer-shared source). [GitHub](https://github.com/dectalk/dectalk)
- praat/praat — no SPDX detected by GitHub. Praat is GPL, but the exact version was not confirmed this session. [GitHub](https://github.com/praat/praat)
- YannickJadoul/Parselmouth — `GPL-3.0`. [GitHub](https://github.com/YannickJadoul/Parselmouth)
- TUD-STKS/VocalTractLab-dev — `GPL-3.0` (articulatory synth). [GitHub](https://github.com/TUD-STKS/VocalTractLab-dev)
- zakaton/Pink-Trombone — `GPL-3.0` (this fork; the original Pink Trombone was MIT. Not verified this session.) [GitHub](https://github.com/zakaton/Pink-Trombone)
- svara (crate) — `GPL-3.0-only`. [crates.io](https://crates.io/crates/svara)
- covarep/covarep — `NOASSERTION` (mixed). [GitHub](https://github.com/covarep/covarep)
- Rocaloid/libllsm — no SPDX from API; a search snippet says UIUC/NCSA. [GitHub](https://github.com/Rocaloid/libllsm)
- bootphon/phonemizer — `GPL-3.0` (wraps eSpeak). [GitHub](https://github.com/bootphon/phonemizer)

### Inferences
- The GPL problem that forced Piper's relicense (below) applies equally to any deterministic engine reusing eSpeak NG's rules, dictionaries or Klatt code. An MIT engine needs its own G2P rules and lexicon from permissive sources.

### Gaps
- MBROLA voice licenses, CMUdict license, and Praat's exact GPL version were not checked.

## Neural engines, kept only as a quality/speed benchmark and as the "model directs deterministic parameters" option

### Takeaway
Current small neural TTS sets the quality bar: UTMOS ~4.4-4.5 and Whisper WER 0-2% for the best ~5-80M models on one CPU thread. Several models now sit below 10M parameters. Licensing is the trap: Piper moved to GPL-3.0 because it embeds eSpeak NG; Supertonic weights are OpenRAIL-M; Kitten TTS 2 weights moved to a custom community license; F5-TTS weights are CC-BY-NC-4.0. The neural-formant line (a model predicting Klatt/formant parameters) is the published bridge if a learned director is ever allowed. Under the current no-NN constraint it is out of scope.

### Cited Findings
- Piper: rhasspy/piper is `MIT` and archived on GitHub (API: archived=true, last push 2025-08-26). Development moved to OHF-Voice/piper1-gpl (`GPL-3.0`), which "embeds espeak-ng for phonemization". Its release notes list "Change license to GPLv3" alongside embedding espeak-ng. The README does not state the reason; the eSpeak NG (GPL-3.0) link is the evident cause, but it is an inference. Voices repo rhasspy/piper-voices is still tagged `license:mit` (per-voice dataset licenses vary). — [OHF-Voice/piper1-gpl](https://github.com/OHF-Voice/piper1-gpl); [releases](https://github.com/OHF-Voice/piper1-gpl/releases); [rhasspy/piper-voices](https://huggingface.co/rhasspy/piper-voices)
- Kokoro-82M: StyleTTS 2 + ISTFTNet, 82M params, weights `Apache-2.0`. Trained on a few hundred hours of permissive or public-domain audio plus synthetic audio from closed TTS providers. That last part raises a provenance question about provider terms of service. Two CC-BY datasets were included (Koniwa CC BY 3.0, SIWIS CC BY 4.0). About $1k of training. G2P is misaki (`Apache-2.0`), and the usage example installs espeak-ng. — [hexgrad/Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M); [hexgrad/misaki](https://github.com/hexgrad/misaki)
- Supertonic 2: 66M params, ONNX, EN/KO/ES/PT/FR; sample code MIT, model `OpenRAIL-M` (a use-restricted license, not OSI-open). M4 Pro CPU RTF 0.012-0.015 at 2 steps (card claim). GitHub repo supertone-inc/supertonic is archived. — [Supertone/supertonic-2](https://huggingface.co/Supertone/supertonic-2)
- Kitten TTS: code `Apache-2.0`. v0.x weights (e.g., nano-0.2) were `Apache-2.0`. Kitten TTS 2 (Pico 7M, Nano 17M, Mini 82M, 1.7B ternary) uses a "Stellon Labs Community License" for weights. Its README says to check each model repo. Conflicts with the benchmark below listing Kitten TTS 2 as Apache-2.0. — [KittenML/KittenTTS](https://github.com/KittenML/KittenTTS); [kitten-tts-nano-0.2](https://huggingface.co/KittenML/kitten-tts-nano-0.2)
- Other code/weight licenses: VITS `MIT`, Glow-TTS `MIT`, StyleTTS2 `MIT`, Matcha-TTS `MIT`, MeloTTS `MIT` (code and HF weights), Chatterbox `MIT` (code and HF weights), F5-TTS code `MIT` but weights `CC-BY-NC-4.0` (Emilia data), Orpheus code `Apache-2.0`, weights `Apache-2.0` (3.78B params, Llama base, gated), NeuTTS Air weights `Apache-2.0` (748M, Qwen2 backbone, Emilia data, gated; GitHub `NOASSERTION`), Kyutai Pocket TTS code `MIT`, weights CC-BY-4.0, sherpa-onnx runtime `Apache-2.0`, MOSS-TTS-Nano `Apache-2.0`. — GitHub API; [HF hub metadata](https://huggingface.co/SWivid/F5-TTS); [ResembleAI/chatterbox](https://huggingface.co/ResembleAI/chatterbox); [neuphonic/neutts-air](https://huggingface.co/neuphonic/neutts-air); [canopylabs/orpheus-3b-0.1-ft](https://huggingface.co/canopylabs/orpheus-3b-0.1-ft); [MOSS-TTS-Nano](https://github.com/OpenMOSS/MOSS-TTS-Nano)
- Independent benchmark (Nov 2026, Eren Gölge): 35 small models, 1 CPU thread on AMD EPYC Rome 2.0 GHz (AVX2), Whisper-large-v3 WER and UTMOS22. Selected rows: nano-edge-tts-standalone v2.3 (3.27M, Apache-2.0) RTF 0.035, 81 ms first audio, WER 1.6%, UTMOS 4.43; Phonon 31M (Apache-2.0) RTF 0.252, 82 ms, 1.6%, 4.43; tiny-voca 4.54M (Apache-2.0) RTF 0.027, 117 ms, WER 3.3%, UTMOS 4.42; Paradee-8M RTF 0.048, WER 0.0%, 4.39; Kitten TTS 2 Nano RTF 0.194, 1151 ms, 1.6%, 4.36; Kokoro-Turbo 79.8M RTF 0.283, 0.0%, 4.47; Supertonic 3 (~99M, OpenRAIL-M) RTF 0.522, 3312 ms; Pocket TTS 109.5M RTF 0.813, 286 ms streaming, 4.40; Kokoro-82M was dropped at RTF 1.16 on one thread. Several card claims failed to reproduce (e.g., Klein-TTS card RTF 0.022 vs. 0.160 measured; Silencio card 8.8x vs. 1.2x). Only a minority of models stream. — [Small CPU TTS Benchmark, Nov 2026](https://erogol.com/small_tts_bench/)
- Neural formant synthesis (arXiv:2306.01957, 2023): maps formant and other phonetic parameters to mel spectrograms rendered by a pretrained vocoder. A HiFi-GAN version beat a mel-driven WaveNet on quality and parameter accuracy. HiFi-Glot (arXiv:2409.14823) adds a glottal source and differentiable resonant filters, beats Praat on perceptual quality for formant manipulation, and is competitive on formant accuracy. — [arXiv:2306.01957](https://arxiv.org/pdf/2306.01957v1.pdf); [arXiv:2409.14823](https://arxiv.org/html/2409.14823)

### Inferences
- Reference targets for "how natural is good enough": UTMOS ~4.4 at WER ≤2% on one thread. A classic formant synth will not reach this; WORLD/HNM-from-tables can get closer. Measure the deterministic engine with the same harness (Whisper-large-v3 WER + UTMOS22 on erogol's five texts) to get directly comparable numbers.
- If a learned component is ever allowed, the cleanest form is a small model emitting Klatt/LF parameter tracks (the inverse of 2306.01957) into the deterministic synth. Controllability, rate robustness and the MIT runtime are preserved, and the model becomes optional. Out of scope under the current constraint.

### Gaps
- Exact Kitten TTS 2 weight license text and Pocket TTS weight license not read directly (secondary sources).- Not researched after the pivot: CoreML/ONNX runtime sizes and AVSpeechSynthesisProviderAudioUnit packaging for neural models (no longer relevant to a deterministic engine).
