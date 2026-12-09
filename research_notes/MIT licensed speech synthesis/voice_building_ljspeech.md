# Building a deterministic (non-neural) voice from LJSpeech: pipeline, algorithms, pitfalls, reachable quality

Scope note: "deterministic" here means no neural networks at build or run time. Classical GMM-HMM forced alignment is statistical (EM-trained Gaussian mixtures, Viterbi decoding) but not neural; per the user's decision relayed by the coordinator, it is treated as a first-class, allowed option. Everything downstream of alignment (pitch, GCI, unit choice, prosody trees) can be pure DSP plus classical statistics.

## 1. LJSpeech facts and LJSpeech-specific pitfalls

### Takeaway
LJSpeech is ~24 h (13,100 clips, 1.11-10.10 s) of one female LibriVox reader at 22,050 Hz/16-bit mono, public domain, but it was decoded from 128 kbps MP3s, segmented automatically on silences, recorded in an ordinary room, and carries some noise/sibilance; no published non-neural (unit selection, diphone, HTS) voice built specifically from LJSpeech turned up.

### Cited findings
- 13,100 clips, total 23:55:17, clip length 1.11-10.10 s (mean 6.57 s), 2.6 GB download, v1.1 — [keithito.com LJ Speech page](https://keithito.com/LJ-Speech-Dataset/)
- 22,050 Hz, 16-bit PCM, mono WAV — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- Single speaker Linda Johnson, recorded 2016-17 for LibriVox; alignment/annotation by Keith Ito — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- Source texts: 7 non-fiction works published 1884-1964 (Arts and Crafts Essays 1893; Chronicles of Newgate Vol. 2 1884; FDR Fireside Chats 1933-42; Marion Harland's Cookery for Beginners 1893; Science-History of the Universe Vol. 5 Biology 1910; Seven Wonders of the Ancient World 1916; Warren Commission Report 1964) — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- Metadata is pipe-delimited UTF-8, three fields: ID, raw transcription, normalized transcription (numbers, ordinals, money expanded to words). An abbreviation table expands Mr./Dr./Capt./Ft.; "Mrs." has no standard expansion — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- 225,715 words, 13,821 distinct words, 1,308,678 characters, mean 17.23 words/clip — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- Known issues stated by the maintainer: clips segmented automatically by silences so boundaries do not always match sentence/clause boundaries; source MP3s were 128 kbps so encoding artifacts may be present; 19 transcriptions contain non-ASCII characters; v1.0 had 30 unannotated WAVs removed in v1.1 — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- License: public domain ("likely public domain in most countries"), no restrictions; citation requested — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- Community reports name noise and sibilants as the two main LJSpeech audio problems; a commenter notes she recorded "in a typical room" and suggests low-pass filtering — [Mozilla Discourse thread](https://discourse.mozilla.org/t/ljspeech-dataset-audio-improvements/64727)
- LJSpeech ground truth scored MOS 4.19 in a LibriTTS-R comparison (used there as a quality reference) — [LibriTTS-R paper, arXiv 2305.18802](https://arxiv.org/pdf/2305.18802)
- The Hi-Fi TTS paper criticizes earlier datasets (LJSpeech listed at 22.05 kHz) for low sample rates and lack of audio quality analysis — [Hi-Fi TTS, arXiv 2104.01497](https://ar5iv.labs.arxiv.org/html/2104.01497)
- Hugging Face hosts auto-generated per-clip tags for LJSpeech (e.g. "moderate reverberation", "almost no noise"); these appear model-generated, not a measured study — [Reeya112/LJSpeech_speaker_tags](https://huggingface.co/datasets/Reeya112/LJSpeech_speaker_tags)
- No search result tied LJSpeech to a Festival/Multisyn/clunits, MaryTTS, or HTS non-neural voice build — (search returned only generic unit-selection material; see [Festival/HTS search context](https://homepages.inf.ed.ac.uk/korin/site/research/unitselection/))

### Inferences
- Use the third (normalized) column of metadata.csv as alignment text, but still run a normalizer pass: "Mrs." is left unexpanded, Roman numerals and some abbreviations survive, and 19 lines have non-ASCII (likely accented names/quotes). A deterministic Swift normalizer plus a lexicon lookup with an OOV report is required before alignment.
- Because clips were cut at silences, not sentences, phrase-final lengthening and boundary tones are not reliably at clip ends; prosody models must use punctuation and pause detection inside clips, not "clip end = sentence end".
- MP3 decode artifacts hurt high-band spectral detail and pitch marking (Lessac reported exactly this for LibriVox MP3s, see section 5). Expect GCI detection to need a robust method (ZFR/SEDREAMS) and the join cost to down-weight >5 kHz cepstra.
- Content domain is archaic non-fiction (Warren Commission report dominates in many analyses); modern UI vocabulary ("Wi-Fi", "Safari", "VoiceOver") will be poorly covered by natural units, which favors diphone/parametric fallback over pure unit selection for screen-reader text.
- At 22,050 Hz the usable band is ~11 kHz: adequate for speech intelligibility; resample to the AU's output rate at runtime.

### Gaps
- No measured SNR or RT60 for LJSpeech was found; reverberation claims are anecdotal or model-tagged. A build tool should measure it itself (e.g. per-clip noise floor from inter-word silences).
- No published diphone/unit-selection/HTS voice built from LJSpeech was found, so there is no direct quality baseline on this exact corpus.

## 2. Forced alignment without neural nets (HMM/GMM allowed, flagged as statistical)

### Takeaway
Recommend Montreal Forced Aligner (MIT; Kaldi Apache-2.0) as an offline build-time tool for the first release, training a speaker-specific GMM-HMM on LJSpeech itself, while designing the bundle format so a later from-scratch Swift HMM/Viterbi aligner can replace it. A Swift monophone flat-start aligner is feasible (weeks), triphone + speaker adaptation is substantially more work.

### Cited findings
- MFA uses a standard GMM/HMM architecture adapted from Kaldi recipes — [McAuliffe et al., Interspeech 2017](https://www.isca-archive.org/interspeech_2017/mcauliffe17_interspeech.pdf)
- MFA training proceeds in stages starting with monophone then triphone GMM-HMMs — [Tradition or Innovation, arXiv 2406.19363](https://arxiv.org/pdf/2406.19363)
- MFA chose Kaldi over HTK because of Kaldi's more permissive license; HTK's license is restrictive — [McAuliffe et al. 2017](https://www.isca-archive.org/interspeech_2017/mcauliffe17_interspeech.html); [MFA LSA 2017 poster](https://montreal-forced-aligner.readthedocs.io/en/v1.0/_downloads/c08c0a663da831c22b71fa189af85c9d/MFA_poster_LSA2017.pdf)
- MFA repository license: MIT (GitHub API, MontrealCorpusTools/Montreal-Forced-Aligner); latest release v3.4.5 published 2026-11-25 — [GitHub repo](https://github.com/MontrealCorpusTools/Montreal-Forced-Aligner)
- MFA pretrained models repo (mfa-models) is CC-BY-4.0; the English MFA acoustic model v3.1.0 is gmm-hmm on MFCC features, license CC BY 4.0 — [mfa-models docs](https://mfa-models.readthedocs.io/en/latest/acoustic/English/English%20MFA%20acoustic%20model%20v3_1_0.html)
- MFA installs via conda-forge (`conda create -n aligner -c conda-forge montreal-forced-aligner`); the pip route needs Kaldi from conda; source build needs OpenFst/OpenGrm/Pynini — [MFA installation docs](https://montreal-forced-aligner.readthedocs.io/en/latest/installation.html)
- Kaldi COPYING describes Apache license headers on contributions (SPDX Apache-2.0) — [Kaldi COPYING](https://github.com/kaldi-asr/kaldi/blob/master/COPYING)
- Gentle (Kaldi-based aligner): MIT — [strob/gentle](https://github.com/strob/gentle)
- Prosodylab-Aligner: MIT (it wraps HTK, whose license is restrictive) — [prosodylab/Prosodylab-Aligner](https://github.com/prosodylab/Prosodylab-Aligner)
- aeneas (DTW alignment of audio against TTS rendering, sentence/fragment level): AGPL-3.0 — [readbeyond/aeneas](https://github.com/readbeyond/aeneas)
- Festvox (includes EHMM aligner and voice-building scripts) uses an X11/MIT-style permissive license with clauses: retain notice, mark modifications, keep authors' names, no endorsement (no exact SPDX id; closest is a custom "MIT-CMU"-style notice) — [festvox COPYING](https://github.com/festvox/festvox/blob/master/COPYING)
- Festival: same style permissive license from Edinburgh CSTR — [festival COPYING](https://github.com/festvox/festival/blob/master/COPYING)
- CMUdict: BSD-2-Clause-style license, Copyright 1993-2015 CMU — [cmusphinx/cmudict LICENSE](https://github.com/cmusphinx/cmudict/blob/master/LICENSE)
- Long-audio alignment approaches for found data fall into audio-to-audio (align against TTS output), acoustic-model-to-audio (modified Viterbi), and text-to-text (ASR then match); Prahallad's modified Viterbi segments monologues without ASR but assumes ~99% text correspondence — [Godambe et al., EURASIP JASMP 2016](https://asmp-eurasipjournals.springeropen.com/articles/10.1186/s13636-016-0084-y)
- Prahallad's thesis proposes modifying Viterbi to process long files in parts without ASR — [Prahallad thesis, CMU](https://www.lti.cs.cmu.edu/people/alumni/alumni-thesis/prahallad_kishore_thesis.pdf); [Prahallad et al. Interspeech 2007](https://www.isca-archive.org/interspeech_2007/prahallad07_interspeech.html)

### Inferences
- LJSpeech is already split into ≤10 s clips with transcripts, so the long-audio problem that dominates the found-data literature does not apply; plain utterance-level forced alignment suffices.
- Option A, shell out to MFA at build time (recommended first). Run `mfa train` on LJSpeech with a CMUdict-derived ARPAbet lexicon (speaker-dependent model trained on 24 h of one voice usually beats a generic pretrained model for boundaries). License implications: MFA code MIT and Kaldi Apache-2.0 are compatible with an MIT toolkit; because MFA is invoked as an external process and nothing is linked or shipped, the toolkit itself stays MIT. If you use the pretrained english_mfa model instead of training your own, the model is CC BY 4.0: attribution needed in docs, and only the alignments (not the model) end up in the bundle. Cost: conda/Python dependency on the build machine; it is not "pure Swift" and not trivially installable from a Mac app.
- Option B, from-scratch Swift GMM-HMM aligner (the long-term pure-Swift path). Components:
  1. Front end: 25 ms Hamming window / 10 ms hop, pre-emphasis, FFT via vDSP/Accelerate `vDSP.FFT`, 26-40 mel filters, log, DCT to 13 MFCC, plus delta and delta-delta (39 dims), per-utterance cepstral mean normalization.
  2. Lexicon: CMUdict (BSD-2-Clause) plus a deterministic letter-to-sound fallback for OOVs (CMUdict covers most of LJSpeech's 13,821 types; log the rest for manual entries).
  3. Topology: 3-state left-to-right HMM per phone (~39 ARPAbet phones + silence + optional short pause between words), diagonal-covariance GMMs.
  4. Flat start: initialize every state with global mean/variance, uniform segmentation; then Viterbi-training (hard EM) or Baum-Welch iterations, splitting mixtures 1→2→4→8 between passes. Viterbi training alone is simpler and adequate for alignment.
  5. Decoding: build a per-utterance linear HMM from the phone string (with optional sil between words) and run log-domain Viterbi with a beam; output phone/state boundaries.
  6. Optional quality steps: word-position-dependent phones, triphone tying via a phonetic decision tree (the large chunk of effort), SAT/fMLLR unnecessary for single speaker.
  Effort estimate: monophone flat-start Viterbi trainer + aligner is a few thousand lines of Swift, CPU-cheap with Accelerate (24 h = ~8.6 M frames at 10 ms). Triphone tying roughly doubles it. Boundary accuracy of monophone models is typically worse than triphone; plan a refinement pass (e.g. snap boundaries to spectral-change peaks or GCI) for diphone cut points.
  License: whatever you write is MIT; reimplementing published algorithms has no license entanglement. Do not port HTK code (restrictive license) or AGPL aeneas code.
- Option C, DTW against a formant-synth rendering (aeneas-style): useful as a cross-check or for sentence-level alignment, but phone-level boundaries from DTW against a dissimilar synthetic voice are coarse; not recommended as the primary phone aligner.
- Verification oracle: a held-out set of ~50 hand-checked clips (or cross-compare MFA vs Swift aligner boundaries, reporting % within 20 ms) should gate any aligner swap.

### Gaps
- MFA's documented support for macOS arm64 via conda-forge was not confirmed on the installation page.
- HTK's exact license text was not fetched; the "restrictive" characterization comes from the MFA authors.
- No published boundary-accuracy numbers specifically on LJSpeech were found.

## 3. Corpus analysis: pitch, GCIs, formants, energy/duration, picking best diphone instances

### Takeaway
Use a robust F0 tracker (pYIN or SWIPE-style; RAPT is a fine classical alternative), a GCI detector that tolerates reverberation and noise (SEDREAMS or ZFR), and rank candidate units by coverage, closeness to the speaker's median F0 and duration, spectral stability at the cut point, and alignment confidence. Pruning by alignment confidence and duration outliers measurably improved found-data unit-selection voices.

### Cited findings
- GCI review (Drugman et al.): on clean speech SEDREAMS and YAGA are best in identification rate and accuracy; ZFR and SEDREAMS are most robust to additive noise and reverberation; DYPSA and Hilbert-envelope methods are outperformed by YAGA and SEDREAMS on all datasets — [Drugman et al., Detection of GCIs: a quantitative review, arXiv 2001.00473](https://arxiv.org/pdf/2001.00473)
- pYIN = YIN plus HMM smoothing over multiple pitch candidates; retains YIN's accuracy, adds robustness at modest cost; candidate set has higher pitch recall than any single YIN threshold — [Mauch & Dixon pYIN paper (core.ac.uk)](https://core.ac.uk/download/30696897.pdf)
- One study (pitch contours) chose SWIPE over pYIN and CREPE for superior RPA50 on its synthetic data — [arXiv 2503.19161](https://arxiv.org/pdf/2503.19161)
- libf0 provides open implementations of YIN, pYIN, SWIPE for comparison — [libf0, ISMIR 2022 LBD](https://archives.ismir.net/ismir2022/latebreaking/000003.pdf)
- Found-data pruning: Godambe et al. used ASR posterior probability and unit duration as confidence measures to prune audiobook (LibriVox "Olive") and Coursera lecture units; posterior flags mislabeled/bad acoustics, duration catches unnaturally short or long units (e.g. reduced "to/the/for/and", hyper-articulated emphasized words); pruning improved MOS, but heavy pruning lowers MOS because units matching predicted duration with energy/F0/MFCC continuity become scarce — [Godambe et al., EURASIP JASMP 2016](https://asmp-eurasipjournals.springeropen.com/articles/10.1186/s13636-016-0084-y)
- The same paper notes found data (audiobooks, lectures) contains disfluent, poorly articulated, clipped or noisy regions because it was not recorded for TTS — [Godambe et al. 2016](https://asmp-eurasipjournals.springeropen.com/articles/10.1186/s13636-016-0084-y)
- Lessac's diphone voice from a LibriVox audiobook: ~1,500 diphones needed in practice (46 phones, 2,116 theoretical); diphone counts in the large corpus were very uneven; the hard part is choosing the one instance that matches in duration, pitch and spectrum and joins smoothly in many contexts; avoid instances with strong coarticulation; MP3 compression and background noise hampered pitch marking — [Baumgartner et al., Blizzard 2012](https://www.isca-archive.org/blizzard_2012/baumgartner12_blizzard.pdf)
- Lessac suggested selecting diphones automatically by building a unit-selection voice, restricting it to diphones, synthesizing a large text corpus and choosing from usage statistics — [Baumgartner et al. 2012](https://www.isca-archive.org/blizzard_2012/baumgartner12_blizzard.pdf)
- Festvox clunits builds acoustic distances from cepstrum plus F0 (or pitch-synchronous LPC), precomputes per-phone-type distance tables, and clusters units with CART (wagon) on phonetic, prosodic, positional features — [Festvox manual, Unit selection databases](http://festvox.org/bsv/c2645.html)

### Inferences
- Concrete per-unit features to compute once and cache: F0 contour (pYIN, 5 ms hop), GCIs (SEDREAMS or ZFR, both pure DSP and implementable with vDSP), RMS energy, MFCC/mel-cepstrum at boundaries, duration z-score per phone, alignment log-likelihood per phone, local SNR (energy vs noise floor of nearest silence), and a voicing-consistency check (F0 voiced vs phone class).
- Diphone instance scoring (lower is better): weighted sum of |F0 − speaker median| at the cut, |duration z|, spectral flux at the half-phone cut point (stability), alignment confidence penalty, emphasis penalty (F0 or energy > ~1.5 SD above phrase mean), position penalty (phrase-initial/final, adjacent to pause), and an optional "join test": average join cost against the top-k candidates of likely neighbors. Formant tracking (LPC root-solving, e.g. order ~ fs/1000+2) adds a vowel-quality outlier check.
- Reverberation proxy: decay tail energy after phrase-final segments; drop units from clips with high late-energy ratios.

### Gaps
- No published pYIN vs RAPT vs SWIPE accuracy comparison on read speech was retrieved; choose by a small hand-labeled LJSpeech check.
- No source quantified how many LJSpeech diphone types have at least N clean instances; must be measured.

## 4. Three voice types from one corpus: diphone, small unit selection, data-driven parametric/formant

### Takeaway
Audiobook evidence (Blizzard 2012, LibriVox data) ranks unit selection/hybrid > diphone ≈ lower unit-selection systems > vocoded HMM for naturalness; a diphone voice built from found audio is "moderate quality with noticeable artifacts" but tiny. For a screen-reader-first macOS voice the pragmatic order is: MBROLA-style diphone first (small, predictable, rate-robust), then a pruned unit-selection voice for naturalness, with data-driven formant/parametric as the most effort and least certain quality.

### Cited findings
- Blizzard 2012 used four Mark Twain LibriVox audiobooks read by John Greenman (male, US English); Toshiba supplied utterance-segmented, automatically aligned text with per-utterance confidence — [King & Karaiskos, Blizzard Challenge 2012](https://www.isca-archive.org/blizzard_2012/king12_blizzard.pdf)
- Blizzard 2012 included a Festival unit-selection benchmark (system B); waveform-concatenation systems (unit selection or hybrid) were generally more natural than HMM systems with a vocoder; no system matched natural speech — [King & Karaiskos 2012](https://www.isca-archive.org/blizzard_2012/king12_blizzard.pdf)
- Lessac's time-domain diphone system on the same audiobook data ranked "just slightly lower than most conventional unit selection systems" on sentence MOS but fared worse on paragraphs; result described as moderate quality with "comparatively few, but still highly noticeable, artifacts"; built for $10 microcontrollers — [Baumgartner et al., Blizzard 2012](https://www.isca-archive.org/blizzard_2012/baumgartner12_blizzard.pdf)
- Lessac found their diphone voice "quite flat and robotic" without localized pitch variation and added a pitch-variation map from another voice; unit selection keeps natural micro-prosody automatically — [Baumgartner et al. 2012](https://www.isca-archive.org/blizzard_2012/baumgartner12_blizzard.pdf)
- Blizzard 2013 English data: ~300 h of chapter-length MP3s plus ~19 h of uncompressed WAV from one female speaker (Lessac Voice Factory), no segment labels provided — [Blizzard 2013 rules](https://synsig.it.helsinki.fi/index.php/Blizzard_Challenge_2013_Rules); data now available to all researchers under the same license — [CSTR Lessac release](https://www.cstr.ed.ac.uk/projects/blizzard/2013/lessac_blizzard2013/)
- MaryTTS (LGPL-3.0) built an English unit-selection voice from the 2013 audiobook data, adding a statistical-model cost to filter candidates — [DFKI publication 6988](https://www.dfki.de/web/forschung/projekte-publikationen/publikation/6988); [MaryTTS LICENSE](https://github.com/marytts/marytts/blob/master/LICENSE.md)
- ILSP's Blizzard 2012 unit-selection system: target cost = phonetic context (2 phones each side) + prosodic context; join cost = pitch continuity + spectral similarity (Euclidean on MFCCs) — [Raptis et al., Blizzard 2012](https://www.isca-archive.org/blizzard_2012/raptis12_blizzard.pdf)
- Festvox advises diphones as the "safe, well tried and stable" option; unit selection gives very natural output but "can produce some very bad synthesis too, when the database has unexpected holes and/or the selection costs fail" — [Festvox manual, Unit selection databases](http://festvox.org/bsv/c2645.html)
- Festvox clunits pre-builds CART trees to pick a candidate cluster per target, avoiding per-candidate target-cost regression at run time and avoiding hand-tuned feature weights; then Viterbi over candidates as in Hunt & Black (CHATR) — [Festvox manual](http://festvox.org/bsv/c2645.html)
- MBROLA (MBR-PSOLA, Dutoit & Leich 1993): diphones are analyzed with a multi-band excitation model and resynthesized at a single constant pitch with fixed harmonic phase relations, so PSOLA joins have no pitch/phase mismatch; the engine takes phonemes + durations + piecewise-linear pitch — [MBROLA (Wikipedia summary)](https://en.wikipedia.org/wiki/MBROLA); follow-up work proposes boundary-dependent phase to reduce phase distortion — [Aholab Eurospeech 99](https://aholab.ehu.es/ahoweb/files/publicaciones/EUROSPEECH99.pdf)
- MBROLA engine is AGPL-3.0 — [numediart/MBROLA](https://github.com/numediart/MBROLA); MBROLATOR (database creation tool) phases: MBE analysis (anaf0, anambe), resynthesis, database_build, from 16 kHz 16-bit audio plus a .seg file listing diphone, first/last/middle sample; has a 22 kHz addendum — [MBROLATOR README](https://github.com/numediart/MBROLATOR)
- Data-driven formant synthesis (KTH): Carlson, Sigvardson, Sjölander 2002 combined rule-based formant synthesis with a corpus unit library; automatic formant extraction was not accurate enough even after manual correction, especially at vowel-vowel transitions; Öhlin & Carlson 2004 added concatenated recorded voiceless segments and was judged more natural than rule-only synthesis — [Carlson et al., Fonetik 2002 (KTH QPSR)](https://www.speech.kth.se/~rolf/MyKTHpapers_6/www.speech.kth.se/prod/publications/files/qpsr/2002/2002_44_1_121-124.pdf); [KTH paper list](https://www.speech.kth.se/~rolf/MyKTHpapers_6/www.speech.kth.se/prod/publications/files/1042.pdf)
- WORLD vocoder (classical, non-neural source-filter analysis/synthesis) is BSD-3-Clause-style (modified BSD) — [mmorise/World LICENSE](https://github.com/mmorise/World/blob/master/LICENSE.txt)
- Screen reader users: blind and low-vision listeners generally have higher listening rates than sighted listeners, and many set device rates very high — [Bragg et al., CHI 2018](https://wildlab.cs.washington.edu/Publications_files/Bragg_CHI2018.pdf); blind users often raise rates above double conversational speed — [Gunderson et al. (abstract)](https://experts.illinois.edu/en/publications/limits-of-intelligibility-of-accelerated-synthesized-speech-by-in/)

### Inferences
- (a) MBROLA-style diphone voice. Size: ~1,500-2,000 diphones × ~150-250 ms each at 22 kHz 16-bit ≈ 15-30 MB raw; with pitch-synchronous storage and simple compression (e.g. 16 kHz, ADPCM or LPC residual) a few MB. Quality: intelligible, flat without good prosody, artifacts audible where a poorly chosen diphone repeats. Fast rates: good, since time-scale changes are pitch-synchronous (TD-PSOLA/MBR-PSOLA) and every phone is present; very high rates degrade with PSOLA's pitch-period skipping but remain usable. Effort: lowest. Offline normalization in Swift: resample each chosen diphone to the speaker's median F0 via PSOLA or harmonic resynthesis and fix phase (MBR-PSOLA idea); do not link AGPL MBROLA/MBROLATOR, reimplement from the papers.
- (b) Small unit-selection voice. Hunt & Black: target cost (phone context, position, predicted F0/duration) + join cost (MFCC distance, F0 and energy continuity at boundary), Viterbi over candidates. Pruning to a size budget: drop low-confidence and duration-outlier units (Godambe), cap instances per (diphone, context-cluster) using clunits-style CART clustering, keep cluster medoids, then greedy "usage-based" pruning by synthesizing a large text set and removing never-selected units. Size: 100-500 MB uncompressed for all 24 h, budget-pruned to tens of MB. Quality: highest naturalness for in-domain text, but found data yields glitches when holes appear; LJSpeech's domain mismatch with UI text makes holes likely. Fast rates: weaker, because unit selection relies on unmodified natural durations; large time compression needs PSOLA/WSOLA on top, and emphatic/variable prosody in audiobook units causes jumpy rhythm at speed.
- (c) Data-driven formant/parametric. Fit per-phone (or per-diphone) Klatt targets (F1-F3 and bandwidths from LPC root tracking, voicing amplitude, frication) from aligned medians, plus statistical duration/F0 models. Size: tiny (kB to low MB). Fast rates: potentially best, since everything is parametric and formant synthesizers stay crisp when time-compressed. Quality: KTH shows extraction errors are the bottleneck and hybrids need recorded voiceless segments; expect "robotic but clear", speaker identity only partly retained. Effort: highest research risk. A middle path is a classical vocoder (WORLD-like spectral envelope + F0 + aperiodicity) with per-diphone parameter templates: still deterministic, more speaker-like than Klatt, more buzz than concatenation.
- Recommended staging for the toolkit: ship (a) first with a shared front end and prosody models, reuse its alignment/feature cache to build (b) as an optional larger "natural" voice, treat (c) as research.

### Gaps
- No quantitative MOS/WER table for Blizzard 2012 systems was extracted (only rankings and qualitative statements).
- No controlled study comparing diphone vs unit-selection vs formant intelligibility at screen-reader rates (>2x) was found; the common claim that power users prefer formant voices at high rates was only found on an unreliable site.
- MBROLA voice database licenses (separate from the AGPL engine) were not verified.

## 5. Deterministic prosody models from the corpus

### Takeaway
Durations: CART/regression trees over phonetic and positional features trained on aligned phone durations (z-scored per phone), as Festival does. Intonation: fit a simple declination + accent model or Tilt/RFC events to pYIN contours, then predict parameters with trees; Fujisaki is the most constrained but harder to fit automatically.

### Cited findings
- Tilt analyzes F0 into a linear sequence of events (pitch accents, boundary tones), each parameterized by continuously varying Tilt parameters, and resynthesizes contours from them — [Taylor 2000, Analysis and synthesis of intonation using the Tilt model](https://www.cstr.ed.ac.uk/downloads/publications/2000/Taylor_2000_b.pdf); [Edinburgh Speech Tools manual, Tilt chapter](https://www.cstr.ed.ac.uk/projects/speech_tools/manual-1.2.0/c16909.htm)
- RFC (rise/fall/connection) matching fits rise and fall shapes to a smoothed F0 contour given approximate event labels; an early RFC analysis was only ~75% reliable — [Taylor & Black 1994](https://www.cstr.ed.ac.uk/downloads/publications/1994/Taylor_1994_c.pdf)
- Dusterhoff & Black 1997 predicted Tilt parameters from TTS features with trees and generated F0 with RMSE 32.5 Hz and correlation 0.60 — [Dusterhoff & Black, ESCA Intonation workshop 1997](https://www.cs.cmu.edu/~awb/papers/ESCA-int97/athens97.html)
- Clustergen/Festival use CART to predict phrase-break locations; Godambe et al. used these CART-predicted breaks for their audiobook unit-selection voices — [Godambe et al. 2016](https://asmp-eurasipjournals.springeropen.com/articles/10.1186/s13636-016-0084-y)
- Festvox builds selection CARTs with its `wagon` tool over phonetic, prosodic (F0, duration), stress, word-position features — [Festvox manual](http://festvox.org/bsv/c2645.html)

### Inferences
- Duration model: per-phone z-score target; features = phone identity, neighbors' classes, stress (CMUdict stress digits), syllable/word/phrase position, distance to next punctuation/pause; regression tree with minimum leaf size (~50) and pruning on held-out RMSE. Trivially deterministic and small (kB). Speaking rate becomes a global scale with nonlinear compression (compress vowels and pauses more than stop closures) for screen-reader speeds.
- Intonation: a robust minimum is a per-phrase linear declination (fit baseline and topline in semitones over LJSpeech phrases) plus accent bumps on stressed syllables of content words, with amplitudes from a tree. Tilt gives richer events; fitting it needs an event detector, which can be a threshold on F0 residual after declination removal. Fujisaki (phrase + accent commands) is physiologically elegant but automatic parameter extraction is fiddly; not recommended first.
- Because LJSpeech prosody is expressive audiobook reading, train on medians and shrink variance; screen-reader voices benefit from calmer, more neutral F0 than the reader's.

### Gaps
- No source compared Tilt vs Fujisaki vs declination+accent on LJSpeech or similar found data.
- Hunt & Black 1996 and Fujisaki primary papers were not fetched in this pass (Hunt & Black is cited via the Festvox manual's [hunt96] reference).

## 6. Making the pipeline easy: voice-building UX references

### Takeaway
Festvox's model is a scripted sequence of explicit, resumable build stages; Apple Personal Voice shows the consumer-grade shape (guided recording, long background processing, private on-device result). A Swift toolkit should combine them: a single "build voice" command/app with named, cached, resumable stages, quality reports at each stage, and listen-and-reject review for diphones.

### Cited findings
- Festvox clunits build steps: collect database, build utterance structures, compute acoustic coefficients, build distance tables, dump selection features, build cluster trees with wagon, build voice description — [Festvox manual](http://festvox.org/bsv/c2645.html)
- MBROLATOR's flow: compile tools, check data, generate analysis parameter files, generate a makefile, execute, test, debug; common errors are mismatched .seg names and odd diphone names — [MBROLATOR README](https://github.com/numediart/MBROLATOR)
- Lessac's diphone tool let a builder audition each candidate diphone in context and accept/reject; frequent diphones were picked by ear, rarer ones defaulted; poorly chosen diphones cause very noticeable degradation since they repeat; rebuilding the database was near instant — [Baumgartner et al. 2012](https://www.isca-archive.org/blizzard_2012/baumgartner12_blizzard.pdf)
- Apple Personal Voice (original): user reads a randomized set of prompts (150 sentences, ~15 min), then the voice is built overnight on-device while charging/locked; training and inference are on-device — [Apple ML research: Personal Voice](https://machinelearning.apple.com/research/personal-voice); [Apple support](https://support.apple.com/en-eg/104993)
- A 2026 report says iOS 26 reduced Personal Voice to 10 prompts with generation in under a minute (single source) — [9to5Mac, March 2026](https://9to5mac.com/2026/03/19/ios-26-made-one-of-iphones-wildest-most-unique-features-a-lot-better/)

### Inferences
- Suggested stages (each writes a cached artifact and a human-readable report): 1) ingest (verify WAV format, checksum, drop non-ASCII or flag), 2) normalize text + lexicon/OOV report, 3) align (MFA or Swift HMM; report per-utterance likelihood outliers), 4) analyze (F0, GCI, energy, MFCC cache), 5) prune (confidence/duration/emphasis/SNR filters with counts), 6) select inventory (diphones or unit clusters to a size budget; coverage report listing missing diphones and fallbacks), 7) normalize units (pitch/phase), 8) train prosody trees, 9) package bundle (versioned binary format + license/attribution manifest recording "LJSpeech, public domain; aligner X"), 10) audition (built-in test sentences at 1x, 2x, 3x rate, plus a reject-and-rebuild loop).
- Accessibility of the builder itself matters for this user: reports should be text (VoiceOver-readable) rather than only waveform plots.
- Piper's recipe is neural and only relevant as UX reference (single config, prepare/train/export commands); it was not researched further here.

### Gaps
- Apple's 10-prompt claim rests on one secondary source.
- No UX study of voice-building tools was found.
