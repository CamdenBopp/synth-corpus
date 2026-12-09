# Parametric speech synthesis: formant, articulatory, statistical, and deterministic vocoders (for an MIT-licensed, deterministic, non-neural TTS engine)

Scope note: mid-task the user narrowed scope to a purely deterministic engine with no neural networks. Neural vocoders are therefore covered by one short "not used" note (in the vocoder section). Effort went to formant synthesis, rule systems, source models, deterministic vocoders (WORLD, STRAIGHT, MLSA/SPTK, LPC), and license status.

Evidence labels used below: items under "Cited Findings" were checked this session against the linked page, repo LICENSE file, or the GitHub license API (queried 2026-12-07). Items marked "(background, not re-verified)" in Inferences come from established literature I know but did not fetch this session; the report writer should treat them as such.

## License table (verified 2026-12-07 via GitHub API `license.spdx_id` and LICENSE files)

| Implementation | What it is | License (SPDX) | MIT-compatible? | Source |
|---|---|---|---|---|
| chdh/klatt-syn | TypeScript Klatt cascade/parallel synth (2019) | MIT | Yes | [GitHub API / repo](https://github.com/chdh/klatt-syn) |
| eSpeak NG (incl. `klatt.c`) | Rule-based multilingual TTS, own formant/wavetable engine + Klatt | GPL-3.0-or-later ("version 3 ... or any later version" in klatt.c header) | No (copyleft) | [klatt.c header](https://raw.githubusercontent.com/espeak-ng/espeak-ng/master/src/libespeak-ng/klatt.c), [repo](https://github.com/espeak-ng/espeak-ng) |
| rhdunn/klatt | Cleaned-up Klatt synth | GPL-3.0 | No | [repo](https://github.com/rhdunn/klatt) |
| rsynth (rhdunn fork; EQ4 mirror) | Iles/Ing-Simmons Klatt-based TTS | GPL-2.0 (as repackaged) | No | [rhdunn/rsynth](https://github.com/rhdunn/rsynth), [EQ4/rsynth](https://github.com/EQ4/rsynth) |
| DECtalk (dectalk/dectalk) | Leaked/shared original DEC/Fonix source | No license (GitHub: NOASSERTION; no LICENSE file; MacPorts: "Restrictive") | No: proprietary, unclear rights | [README](https://github.com/dectalk/dectalk/blob/develop/README.md), [MacPorts](https://ports.macports.org/port/dectalk/details/), [go-dectalkdapi](https://github.com/icedream/go-dectalkdapi) |
| Pink Trombone (original, Neil Thapen 2017) | Browser articulatory toy (waveguide tract + LF-style glottis) | MIT (notice in page source) | Yes | [dood.al/pinktrombone](https://dood.al/pinktrombone/) |
| zakaton/Pink-Trombone | Modular fork | GPL-3.0 | No | [repo](https://github.com/zakaton/Pink-Trombone) |
| VocalTractLab (TUD-STKS VocalTractLab-dev, VocalTractLabBackend-dev) | 3D articulatory synth | GPL-3.0 | No | [repo](https://github.com/TUD-STKS/VocalTractLab-dev) |
| HTS (patch to HTK) | HMM training | Modified/new BSD patch, but HTK's own (non-free) license applies once applied | Patch yes; HTK no | [Zen APSIPA 2009](https://www.cstr.ed.ac.uk/downloads/publications/2009/zen_APSIPA2009.pdf) |
| hts_engine API | HTS runtime synthesizer (MLSA) | Modified BSD (BSD-3-Clause) | Yes | [hts-engine.sourceforge.net](https://hts-engine.sourceforge.net), [Debian README](https://sources.debian.org/src/htsengine/1.10-7/README) |
| Merlin | DNN-SPSS toolkit | Apache-2.0 | Yes (permissive; NOTICE/patent clause) | [repo](https://github.com/CSTR-Edinburgh/merlin) |
| MaryTTS | Java TTS incl. HMM voices | LGPL-3.0 (GitHub shows NOASSERTION; LICENSE.md says LGPL v3) | No (weak copyleft) | [LICENSE.md](https://raw.githubusercontent.com/marytts/marytts/master/LICENSE.md) |
| WORLD (mmorise/World) | Deterministic vocoder | Modified BSD (BSD-3-Clause text; GitHub shows NOASSERTION) | Yes | [LICENSE.txt](https://raw.githubusercontent.com/mmorise/World/master/LICENSE.txt) |
| SPTK (sp-nitech/SPTK, v4) | MLSA/mel-cepstral DSP toolkit | Apache-2.0 | Yes | [repo](https://github.com/sp-nitech/SPTK) |
| legacy STRAIGHT (Kawahara) | MATLAB/Octave vocoder | Apache-2.0 (opened after 2018-07-15; commercial license also via Kansai TLO) | Yes | [repo](https://github.com/HidekiKawahara/legacy_STRAIGHT), [Kawahara page](https://web.wakayama-u.ac.jp/~kawahara/index_e.html) |
| LPCNet (xiph) | Neural LPC vocoder (not used) | BSD-3-Clause | Yes | [repo](https://github.com/xiph/LPCNet) |
| HiFi-GAN / Vocos / BigVGAN / WaveRNN(fatchord) / iSTFTNet (rishikksh20) | Neural vocoders (not used) | MIT / MIT / MIT / MIT / Apache-2.0 | Yes | GitHub API on [jik876/hifi-gan](https://github.com/jik876/hifi-gan), [gemelo-ai/vocos](https://github.com/gemelo-ai/vocos), [NVIDIA/BigVGAN](https://github.com/NVIDIA/BigVGAN), [fatchord/WaveRNN](https://github.com/fatchord/WaveRNN), [rishikksh20/iSTFTNet-pytorch](https://github.com/rishikksh20/iSTFTNet-pytorch) |

## Formant synthesis (Klatt/KLSYN88, DECtalk, MITalk, eSpeak NG, rsynth, klatt ports) and why screen-reader users favour it

### Takeaway
The only clean MIT-licensed Klatt implementation found is chdh/klatt-syn (TypeScript, 2019, based on Klatt 1980 and the last C `klsyn`); every other runnable formant engine is GPL (eSpeak NG, rsynth, rhdunn/klatt) or proprietary/unlicensed (DECtalk). Klatt's published equations and parameter tables are free to reimplement, so a clean-room MIT Klatt engine is legally straightforward; the hard, valuable part (DECtalk's rule set) is not licensable and must be rebuilt from published papers.

### Cited Findings
- DECtalk was developed by Digital Equipment Corporation in 1983 (announced December 1983), based largely on Dennis Klatt's MIT work, whose source-filter algorithm was known as KlattTalk or MITalk — [Wikipedia: DECtalk](https://en.wikipedia.org/wiki/DECtalk)
- DECtalk IP history: sold to Force Computers (early/mid-2000), then in December 2001 to Fonix Speech (now SpeechFX), which still sells it as a small-footprint TTS — [Wikipedia: DECtalk](https://en.wikipedia.org/wiki/DECtalk)
- Klatt's own account of the commercialization: "How Klattalk became DECtalk: An Academic's Experiences in the Business World", Speech Tech '87, pp. 293–294 — cited in [Wikipedia: DECtalk](https://en.wikipedia.org/wiki/DECtalk)
- DECtalk source on GitHub: files were shared by original developer the late Edward Bruckert on the DECtalk mailing list in Oct/Nov 2015, plus more code added by another developer in 09/2022; the `master` branch is "literally just the source code dumped into the /src folder". No LICENSE file; GitHub reports NOASSERTION (repo active, last push 2026-10-08, ~480 stars) — [dectalk README](https://github.com/dectalk/dectalk/blob/develop/README.md), GitHub API
- MacPorts lists the dectalk port license as "Restrictive"; a wrapper author calls DECtalk abandonware but "still not 100% open for any open-source project to simply include or even link against", licensing only their wrapper as MIT — [MacPorts](https://ports.macports.org/port/dectalk/details/), [go-dectalkdapi](https://github.com/icedream/go-dectalkdapi)
- eSpeak NG's `klatt.c`: Copyright 2008 Jonathan Duddington, 2013–2016 Reece H. Dunn, "Based on a re-implementation by (c) 1993,94 Jon Iles and Nick Ing-Simmons of the Klatt cascade-parallel formant synthesizer", GPL v3 or later — [klatt.c](https://raw.githubusercontent.com/espeak-ng/espeak-ng/master/src/libespeak-ng/klatt.c)
- eSpeak NG is very active (last push 2026-12-06, ~7.1k stars) and supports 136 languages and accents in the development version — GitHub API; [languages.md](https://github.com/espeak-ng/espeak-ng/blob/master/docs/languages.md)
- klatt-syn: TypeScript redevelopment of Klatt's synthesizer by Christian d'Heureuse (2019), based on Klatt 1980 and the last known C version `klsyn`; amplitude parameter meanings were changed so they are not directly compatible with original Klatt values; MIT license; npm package `klatt-syn`, GUI in `klatt-syn-app` — [klatt-syn](https://github.com/chdh/klatt-syn), [source-code.biz/klattSyn](https://www.source-code.biz/klattSyn)
- Klatt 1980 JASA paper ("Software for a cascade/parallel formant synthesizer") is available as PDF — [Klatt 1980 PDF](https://www.fon.hum.uva.nl/david/ba_shs/2009/klatt-1980.pdf); original klatt C code archived at [CMU AI Repository](https://www.cs.cmu.edu/Groups/AI/util/areas/speech/systems/klatt/0.html); Praat ships a KlattGrid implementation documented at [Praat manual](https://www.fon.hum.uva.nl/praat/manual/KlattGrid.html) and [Weenink, KlattGrid paper](https://dare.uva.nl/id/de64174c-b05f-4316-b3d3-ea52d49bacc7)
- Fast-speech intelligibility: formant-synthesized fast speech is less intelligible than fast natural speech and the gap grows with rate; a broader evaluation (formant, diphone, unit selection, HMM) found unit selection most intelligible across rates, but systems used different speakers and undisclosed compression methods — [Valentini-Botinhao et al., Interspeech 2014](https://www.isca-archive.org/interspeech_2014/valentinibotinhao14_interspeech.pdf)
- Same paper: for HSMM voices, generating at normal rate then applying linear time compression gave the most intelligible speech at all tested rates (English); for German, duration-model interpolation was better at moderate rates but linear compression won at very high rates, for both blind and sighted listeners; "using fast speech data does not necessarily create more intelligible voices" — [Valentini-Botinhao et al. 2014](https://www.isca-archive.org/interspeech_2014/valentinibotinhao14_interspeech.pdf)
- Blind listeners preferred the less natural-sounding formant synthesis over diphone synthesis for intelligibility at very fast rates (Moos & Trouvain) — [ResearchGate: Comprehension of ultra-fast speech](https://www.researchgate.net/publication/228846770_Comprehension_of_ultra-fast_speech-blind_vs_normally_hearing_persons)
- Blind listeners understood HSMM sentences at 8–9 syllables/s better than sighted listeners — [Pucher et al., Interspeech 2010](https://www.cstr.ed.ac.uk/downloads/publications/2010/IS100294.pdf)
- Sighted people comprehend about 10 syllables/s; some visually impaired people up to 25 syllables/s; a screen-reader user is quoted preferring synthesis that is clear at high speed over more natural output — [University of Melbourne accessibility newsletter](https://www.unimelb.edu.au/accessibility/newsletters/newsletter-4)
- Blind and low-vision people generally have higher listening rates, likely from early exposure to fast synthetic speech; many set device rates very high to maximize efficiency — [Bragg et al., CHI 2018](https://wildlab.cs.washington.edu/Publications_files/Bragg_CHI2018.pdf)
- A Google UX study with visually impaired screen reader users reports blind listeners' TTS feedback has traditionally been less favourable, possibly due to greater auditory sensitivity — [Podsiadło, Interspeech 2016](https://www.isca-archive.org/interspeech_2016/podsiado16_interspeech.pdf)
- Users actively seek DECtalk on modern platforms (e.g. AppleVis "DECtalk for iOS" thread) — [AppleVis forum](https://applevis.com/forum/ios-ipados/dectalk-ios)

### Inferences
- (background, not re-verified) Klatt 1980 architecture: 5 kHz-bandwidth synth at 10 kHz, 5 ms parameter frames, ~39 control parameters; cascade branch of 5 (+ optional 6th) second-order digital resonators for voiced sonorants, parallel branch with per-formant amplitude controls (A1–A6, AB bypass) for fricatives/bursts; nasal pole/zero pair (FNP/FNZ); voicing source = impulse train through low-pass resonators (RGP/RGZ/RGS); frication/aspiration from LCG noise, pitch-synchronously modulated. Resonator: y[n]=A x[n]+B y[n-1]+C y[n-2], C=-exp(-2πBW T), B=2exp(-πBW T)cos(2πF T), A=1-B-C; antiresonator is the inverse FIR. This is ~100 lines of DSP and costs well under 1% of a modern core.
- (background) KLSYN88 / Klatt & Klatt 1990 (JASA 87:820) added the KLGLOTT88 source: polynomial glottal flow with open quotient (OQ), spectral tilt (TL, extra low-pass), flutter (FL), diplophonia (DI), breathiness/aspiration (AH, plus noise modulated by glottal open phase), and tracheal pole/zero pairs; it was used to model female and male voice quality. The LF model (Fant, Liljencrants & Lin 1985) is the more accurate 4-parameter (Tp, Te, Ta, Ee) derivative-flow model; both are deterministic and patent-free to implement.
- (background) Cascade vs parallel: cascade gets formant amplitudes "for free" and correct relative levels for vowels (fewer parameters, more natural vowels); parallel is needed for fricatives/stops and gives independent amplitude control but needs careful sign/level tuning to avoid spectral zeros. Holmes showed a well-tuned parallel synthesizer can copy-synthesize natural utterances near-indistinguishably, demonstrating the ceiling is the control rules, not the synthesizer.
- (background) MITalk (Allen, Hunnicutt & Klatt, "From Text to Speech: The MITalk System", Cambridge UP 1987) documents the full pipeline: morph decomposition with a ~12k-morph lexicon, letter-to-sound rules, stress rules, Klatt's segmental duration rules (inherent duration × multiplicative rule factors with a minimum-duration floor: DUR = MINDUR + (INHDUR − MINDUR) × PRCNT/100), and F0 hat-pattern rules. Klatt 1987 JASA "Review of text-to-speech conversion for English" is the canonical survey and includes audio examples of the history. These books/papers are the legally clean route to DECtalk-class rules.
- eSpeak NG has two output paths: its default engine is a formant-based/wavetable additive synthesizer driven by per-phoneme formant data (fast, very small), and an optional Klatt path (`klatt`, `klatt2`... voice variants). Both are GPL-3.0-or-later; nothing from it can be copied into an MIT engine, though phoneme inventories' published linguistic facts are not copyrightable.
- Why screen-reader users favour DECtalk/eSpeak (synthesis of the evidence above): (1) intelligibility holds up under heavy time compression because formant synthesis produces crisp, consistent, exaggerated formant transitions with no concatenation joins or statistical smoothing; (2) output is deterministic, so the same word always sounds identical, which trains listeners to recognise word "shapes" at 400–900 wpm; (3) near-zero latency and tiny CPU, so speech stops/starts instantly on each keystroke. I found no published latency measurement comparing them, so (3) rests on architecture, not measured data.
- Design implication: rate control should be applied as linear compression of segment/pause durations at the parameter level (cheap and exact in a formant or vocoder engine) rather than modelling "fast speech" prosody, per Valentini-Botinhao 2014.

### Gaps
- Could not fetch Klatt & Klatt 1990 or Klatt 1987 review text this session; parameter lists above are from background knowledge.
- No published 2020s study directly compares DECtalk, eSpeak NG, HMM, and neural voices at screen-reader rates (400–900 wpm) with SUS/MRT. Quantified wpm ceilings per engine are anecdotal.
- No quantitative MOS for eSpeak NG or DECtalk was found this session (Blizzard never included them).
- Sensimetrics' commercial Klatt (HLsyn/SenSyn) license/availability not checked.
- Original rsynth (Ing-Simmons) license prior to the GPL-2.0 repackaging not verified; treat as GPL.
- Exact status of DECtalk rights holder (SpeechFX) in 2026 not verified.

## Articulatory synthesis (VocalTractLab, Pink Trombone, Gnuspeech/TRM, Maeda)

### Takeaway
Articulatory synthesis is deterministic and physically interpretable but still below formant/vocoder quality for TTS, and its main high-quality implementation (VocalTractLab) and Gnuspeech are GPL. Pink Trombone's original code is MIT but is a toy (real-time 1D waveguide, no TTS control rules).

### Cited Findings
- Pink Trombone (Neil Thapen, 2017): page source carries an MIT permission notice; references J. O. Smith's physical audio signal processing and Lu & Smith's glottal source modeling for singing synthesis — [dood.al/pinktrombone](https://dood.al/pinktrombone/)
- A popular modular fork (zakaton/Pink-Trombone) is relicensed GPL-3.0 — so build from Thapen's original, not the fork — [zakaton/Pink-Trombone](https://github.com/zakaton/Pink-Trombone)
- VocalTractLab (TU Dresden, Birkholz group): VocalTractLab-dev and VocalTractLabBackend-dev are GPL-3.0; last push 2024-07 — [VocalTractLab-dev](https://github.com/TUD-STKS/VocalTractLab-dev), GitHub API

### Inferences
- (background) Gnuspeech (Hill, Manzara & Taube-Schock; NeXT "TextToSpeech" 1990s, GNU project since 2002) uses the Tube Resonance Model (TRM): a 10-section (8 regions via Carré's Distinctive Region Model) waveguide tube plus nasal branch, driven by "Monet" posture/diphone rules; GNU GPL (v3 for current releases). Verify on the GNU page; my fetch returned nothing.
- (background) Maeda's model (1982/1990) is a statistically derived 7-parameter articulatory model (jaw, tongue body/dorsum/tip, lips, larynx) driving a time-domain transmission-line tract; used in research (e.g., VTL predecessors), no standard permissively-licensed implementation identified.
- (background) VocalTractLab with gestural score control reached naturalness comparable to diphone-era synthesis in German listening tests in Birkholz's papers, but requires hand-crafted or acoustic-to-articulatory-inverted gestures per language; cost is high (3D geometry → area function → time-domain tube simulation at high internal rates) though real-time on a modern CPU. Not a practical first choice for a multilingual screen-reader engine.

### Gaps
- Gnuspeech's exact license and VocalTractLab MOS/intelligibility numbers were not retrieved (site fetches returned nothing).
- No measured RTF figures for VTL/TRM gathered.

## Statistical parametric (HTS, Merlin, DNN-SPSS, MaryTTS HMM) and what limited quality

### Takeaway
hts_engine API (BSD-3-Clause) is the only permissively licensed, deterministic, tiny statistical-parametric runtime; but the HTS training side depends on non-free HTK. SPSS quality was capped by over-smoothing of generated parameters and by buzzy source-filter vocoders, which is exactly the problem a deterministic engine inherits if it uses a mel-cepstral vocoder.

### Cited Findings
- HTS training is released as a patch to HTK under new/simplified BSD, but once applied users must obey HTK's license — [Zen et al., APSIPA 2009](https://www.cstr.ed.ac.uk/downloads/publications/2009/zen_APSIPA2009.pdf)
- hts_engine API runtime: Modified BSD; README asks (does not require) commercial users to notify the HTS group — [hts_engine site](https://hts-engine.sourceforge.net), [Debian README](https://sources.debian.org/src/htsengine/1.10-7/README)
- Merlin: Apache-2.0, unmaintained since 2020-03 — [repo](https://github.com/CSTR-Edinburgh/merlin), GitHub API
- MaryTTS: LGPL-3.0; it bundles hts_engine (BSD) — [LICENSE.md](https://raw.githubusercontent.com/marytts/marytts/master/LICENSE.md)
- HSMM duration control uses variance scaling d_i = μ_i + ρσ_i; this is the standard rate-control method in HSMM synthesis but is often insufficient at very fast rates; HTS voices in that study used 59 mel-cepstral coefficients extracted at 48 kHz — [Valentini-Botinhao 2014](https://www.isca-archive.org/interspeech_2014/valentinibotinhao14_interspeech.pdf)

### Inferences
- (background) Zen, Tokuda & Black, "Statistical parametric speech synthesis" (Speech Communication 51, 2009) names three quality limiters: vocoder quality, acoustic-model accuracy, and over-smoothing; global variance (GV, Toda & Tokuda 2007) partially compensates over-smoothing. In Blizzard Challenges ~2005–2010, HTS voices matched unit selection on intelligibility (often best WER) but scored below it on naturalness.
- An HTS-style runtime is attractive for determinism and size (a voice is a few MB of decision trees + Gaussians), but training data/tooling bring license baggage (HTK). For an MIT engine, the reusable idea is the parameter generation algorithm (MLPG with delta constraints), which is published math and can be clean-roomed.

### Gaps
- Specific Blizzard MOS/WER numbers for HTS vs unit selection vs formant were not fetched this session.

## Deterministic vocoders and source models (WORLD, STRAIGHT, MLSA/SPTK, LPC, harmonic+noise, glottal models); neural vocoders not used

### Takeaway
For a deterministic MIT engine, WORLD (BSD-3-Clause, real-time C++) is the best-licensed, best-documented high-quality vocoder; SPTK v4 (Apache-2.0) supplies MLSA filtering; legacy STRAIGHT is now Apache-2.0 but MATLAB-only. Pair a formant or spectral-envelope front end with an LF/KLGLOTT88 glottal source plus shaped aperiodicity to avoid the classic "buzzy" impulse-train sound.

### Cited Findings
- WORLD (Morise, Yokomori & Ozawa, IEICE Trans. Inf. & Syst. E99-D(7):1877–1884, 2016): designed because earlier high-quality vocoders were too costly for real time; "has not only sound quality but also quick processing"; three analysis algorithms (F0, spectral envelope, aperiodicity) plus one synthesis algorithm — [J-STAGE](https://www.jstage.jst.go.jp/article/transinf/E99.D/7/E99.D_2015EDP7457/_article)
- WORLD code license: BSD-3-Clause style (Copyright 2010 M. Morise; redistribution with notice, no endorsement); repo active (last push 2026-10-09) — [LICENSE.txt](https://raw.githubusercontent.com/mmorise/World/master/LICENSE.txt)
- SPTK v4 is Apache-2.0 and actively maintained (push 2026-10-06) — [sp-nitech/SPTK](https://github.com/sp-nitech/SPTK)
- legacy STRAIGHT: widely used research vocoder since 1999; opened to the public after 2018-07-15; MATLAB R2018a / GNU Octave 4.0.0; Apache-2.0 on GitHub; separate commercial licensing via Kansai TLO — [Kawahara page](https://web.wakayama-u.ac.jp/~kawahara/index_e.html), [GitHub](https://github.com/HidekiKawahara/legacy_STRAIGHT), [pylstraight](https://pypi.org/project/pylstraight/)
- Neural vocoders, not used (user requirement: no neural networks). For the record: HiFi-GAN, Vocos, BigVGAN, fatchord WaveRNN are MIT, iSTFTNet (rishikksh20) Apache-2.0, LPCNet BSD-3-Clause (LPCNet <3 GFLOPS); Vocos paper reports CPU xRT of 169.6 vs 5.8 (HiFi-GAN), 14.4 (iSTFTNet), 0.40 (BigVGAN) — [Vocos paper](https://arxiv.org/pdf/2306.00814), [LPCNet](https://arxiv.org/abs/1810.11846), GitHub API

### Inferences
- (background) WORLD components: DIO/Harvest (F0), CheapTrick (pitch-adaptive spectral envelope), D4C (band aperiodicity), and a minimum-phase-response overlap-add synthesizer. In Morise 2016, WORLD rated close to or above STRAIGHT in MUSHRA-type tests with a large speed advantage. It runs many times faster than real time on one CPU core; deterministic given fixed parameters (its noise generator is a seeded PRNG—fix the seed for bit-exact output).
- (background) MLSA (Imai 1983) filter: approximates exp of a mel-cepstrum via a Padé-approximant cascade, excited by pulse/noise mixed excitation. Cheap (tens of MACs per sample at order ~24–40) and what HTS used; its pulse-train excitation is the primary source of "buzziness". Mixed/multi-band excitation or WORLD's aperiodicity-weighted synthesis fixes much of it.
- (background) LPC (all-pole, Levinson-Durbin) is the cheapest deterministic vocoder (order 10–18 at 8–16 kHz); quality limited by impulse/noise excitation and by all-pole inability to model nasals; residual-excited or glottal-inverse-filtered LPC (e.g., GlottHMM/GlottDNN-style glottal pulse libraries) improves naturalness. Harmonic-plus-noise models (Stylianou HNM) give high copy-synthesis quality with explicit maximum-voiced-frequency control and clean time/pitch scaling.
- Recommendation for this project: a Klatt-style cascade/parallel formant synthesizer with KLGLOTT88 or LF source, written fresh in MIT, gives the screen-reader-favoured properties (intelligibility under compression, latency, determinism, tiny footprint). If higher naturalness is wanted later, add an alternative back end that renders the same parameter track through a WORLD-style (BSD) minimum-phase synthesizer with spectral envelopes derived from formants, keeping the whole engine deterministic. The rule system (MITalk/Klatt duration and F0 rules, coarticulation/locus-equation transitions) is where quality is won; reimplement from MITalk book and Klatt 1987, not from DECtalk or eSpeak NG source.

### Gaps
- Morise 2016 numeric MOS/RTF tables not extracted (abstract only fetched).
- No quantified MOS comparison formant vs WORLD-resynthesized vs HTS was retrieved; SUS/MRT figures for DECtalk vs modern engines not found.
- MLSA/SPTK CPU cost and WORLD RTF figures are background knowledge, not measured here; they should be benchmarked on the target M2.
