# TTS front end (normalization, G2P, lexicons, prosody) and component licensing for an MIT-licensed, deterministic engine

Scope note: partway through, the coordinator passed on a scope change from the user. The engine must be purely deterministic, with no neural networks anywhere, front end included. Neural G2P tools (DeepPhonemizer, misaki's neural parts, g2p_en, OpenPhonemizer) appear below only as accuracy and licensing reference points. License SPDX IDs marked "(GitHub API)" were read from the GitHub repository metadata on 2026-12-07. "NOASSERTION" means GitHub could not map the license to an SPDX ID, so I read the license text directly where that mattered.

## Text normalization (rule-based): which permissive frameworks exist for numbers, dates, currency, abbreviations, URLs and punctuation?

### Takeaway
The best permissive, deterministic base is NVIDIA NeMo-text-processing (Apache-2.0). It is a set of Pynini/OpenFst WFST grammars (Pynini is Apache-2.0) that can be exported to FAR files and run in Google's Sparrowhawk C++ runtime (Apache-2.0, archived). A licensing trap sits underneath the popular Python alternatives: num2words is LGPL-2.1, and both gruut and misaki use it for verbalization. Screen-reader punctuation verbosity is not covered by any of these frameworks and has to be written by hand.

### Cited Findings
- NVIDIA/NeMo-text-processing: Apache-2.0, actively maintained (last push 2026-12-07) — (GitHub API) [repo](https://github.com/NVIDIA/NeMo-text-processing)
- NeMo TN/ITN grammars are written in Pynini, a toolkit on top of OpenFst. They are exported as OpenFst Archive (.FAR) files and deployed in Sparrowhawk (C++) — [NVIDIA docs](https://docs.nvidia.com/nemo-framework/user-guide/latest/nemotoolkit/nlp/text_normalization/wfst/intro.html); [NeMo ITN paper, arXiv 2104.05055](https://arxiv.org/abs/2104.05055v2)
- The NeMo WFST grammars use the tropical semiring. The paper describes standard WFST normalization as not context-aware, so ambiguous tokens are resolved by fixed weights or rule order rather than by context — [arXiv 2104.05055](https://ar5iv.labs.arxiv.org/html/2104.05055)
- Pip install of NeMo-text-processing is not supported on macOS or Windows because of the Pynini dependency. conda-forge is the fallback — [NVIDIA docs](https://docs.nvidia.com/nemo-framework/user-guide/latest/nemotoolkit/nlp/text_normalization/wfst/intro.html)
- kylebgorman/pynini: Apache-2.0 — (GitHub API) [repo](https://github.com/kylebgorman/pynini)
- google/sparrowhawk: Apache-2.0, archived, last push 2018 — (GitHub API) [repo](https://github.com/google/sparrowhawk)
- Sparrowhawk is a pared-down open-source version of Google's internal Kestrel, released without Kestrel's grammars — [NVIDIA blog](https://developer.nvidia.com/blog/text-normalization-and-inverse-text-normalization-with-nvidia-nemo)
- savoirfairelinux/num2words: LGPL-2.1 — (GitHub API) [repo](https://github.com/savoirfairelinux/num2words)
- gruut (MIT) uses a num2words fork and Babel for number, date and currency verbalization, and pycrfsuite for some steps — [gruut README](https://github.com/rhasspy/gruut)
- misaki (Apache-2.0) lists spaCy and num2words as dependencies — [misaki README](https://github.com/hexgrad/misaki)
- gruut supports SSML, including inline and external W3C PLS pronunciation lexicons (`<lexicon>`, `<lookup>`) — [gruut README](https://github.com/rhasspy/gruut)
- Festival's core license is a permissive, MIT-like Edinburgh license: free use, modification and sale, provided that modifications are clearly marked, the original authors' names are kept, and the names are not used for endorsement — [festival COPYING](https://github.com/festvox/festival/blob/master/COPYING)

### Inferences
- A deterministic MIT engine can port or embed NeMo's English TN grammars (Apache-2.0 is compatible with distribution inside an MIT project, as long as the NOTICE and license are kept). It can then compile them to FSTs and run them with OpenFst (Apache-2.0) in a native runtime, rather than shipping Python.
- To avoid the LGPL in num2words, use the NeMo grammars or write a small number verbalizer. Do not depend on gruut's or misaki's normalization paths unless num2words is removed.
- Screen-reader needs (punctuation verbosity levels, reading symbols and emoji by name, spelling URLs, character-by-character reading) are outside NeMo's TTS scope. Unicode CLDR annotations are the usual data source for emoji names. CLDR is under the Unicode License (Unicode-3.0, permissive), but I did not verify that in this session.

### Gaps
- I did not verify the OpenFst license from a primary source in this session. It is widely reported as Apache-2.0.
- I did not check how complete NeMo's English grammars are for URLs, emoji and e-mail addresses.
- eSpeak NG's own normalization rules (in its `*_list` and `*_rules` files) are GPL-3.0-or-later, the same as the rest of eSpeak NG, so they cannot be copied.

## G2P: lexicons, their licenses and quality

### Takeaway
CMUdict is the permissive backbone: BSD-2-Clause-style, 135,166 lines in the current file, and its README says use for any research or commercial purpose is "completely unrestricted". Moby Pronunciator II is public domain by the author's 2001 grant. Britfone (MIT) and ipa-dict (MIT repository) add British and multilingual coverage. Unisyn is research or non-commercial only and cannot be used. Wiktionary-derived data (WikiPron) carries Wiktionary's own CC BY-SA terms, a share-alike data license that needs care.

### Cited Findings
- cmusphinx/cmudict LICENSE: "Copyright (C) 1993-2015 Carnegie Mellon University". Its two clauses (keep the notice in source, reproduce it in binaries) plus disclaimer match BSD-2-Clause; GitHub reports NOASSERTION — [CMUdict LICENSE](https://github.com/cmusphinx/cmudict/blob/master/LICENSE)
- The CMUdict README says use "for any research or commercial purpose is completely unrestricted" and asks for acknowledgement. It also warns that "we expect a number of errors, omissions and inconsistencies" — [CMUdict README](https://github.com/cmusphinx/cmudict)
- cmudict.dict has 135,166 lines as of the 2025-10 master (counted 2026-12-07; this count includes alternate pronunciations) — [cmudict.dict](https://github.com/cmusphinx/cmudict/blob/master/cmudict.dict)
- In Black, Lenzo and Pagel (1998), CMUdict LTS was harder than other lexicons because "it contains many more 'foreign' words" (names). That is a known quality characteristic of CMUdict — [Black et al. 1998](https://arxiv.org/abs/cmp-lg/9808010)
- Moby Pronunciation List (Moby Pronunciator II) by Grady Ward: Project Gutenberg marks it "Public Domain material by grant from the author, January, 2001". An older 1993 readme carries a commercial "All Rights Reserved" license, so the provenance of any specific copy matters — [Project Gutenberg #3205](https://gutenberg.org/ebooks/3205); [1993 readme](https://svn.ofb.net/svn/egnor/puzz/data/mobypron.readme)
- Unisyn: "the Unisyn lexicon is currently released under a license for non-commercial use only". The license limits use to research purposes — [CSTR Unisyn](https://www.cstr.ed.ac.uk/projects/unisyn); [license](https://www.cstr.ed.ac.uk/projects/unisyn/license.html)
- A CSTR researcher's page says Unisyn is non-commercial only because it is jointly owned by Nuance (secondary source) — [Combilex page](https://homepages.inf.ed.ac.uk/korin/site/research/combilex/)
- JoseLlarena/Britfone (British English): MIT — (GitHub API) [repo](https://github.com/JoseLlarena/Britfone)
- open-dict-data/ipa-dict: the repository is MIT, but at least one dataset (German) is Wiktionary-based and released under CC BY-SA, so licenses vary per file — (GitHub API) [repo](https://github.com/open-dict-data/ipa-dict)
- CUNY-CL/wikipron: the software is Apache-2.0. The README says "Wiktionary data in the data/ directory has its own licensing terms" and links to Wiktionary:Copyrights (CC BY-SA). WikiPron provides about 2.5 million word/pronunciation pairs — (GitHub API) [WikiPron README](https://github.com/CUNY-CL/wikipron); [LREC 2020](https://aclanthology.org/2020.lrec-1.521)
- misaki ships "gold" and "silver" English dictionaries in `misaki/data`, under the repository's Apache-2.0 license — [misaki](https://github.com/hexgrad/misaki)
- Festival's LTS training paper (Black et al. 1998) used OALD, CMUdict, BRULEX (French) and DE-CELEX (German) — [Black et al. 1998](https://www.cstr.ed.ac.uk/downloads/publications/1998/Black_1998_a.pdf)

### Inferences
- A recommended English lexicon stack: CMUdict (BSD-2-Clause) as the base, Moby (PD) for gap words, Britfone (MIT) for en-GB, and misaki's gold dictionary (Apache-2.0) as a cross-check. Keep each source's attribution notice in a THIRD_PARTY file.
- Treat Wiktionary/WikiPron data as CC BY-SA-3.0/4.0. Using it as an "evaluation oracle" is lower-risk than bundling it. Bundling a derived lexicon would arguably make that data file share-alike, though not the MIT code. Separate the data package if it is used.
- CMUdict's known weaknesses (stress inconsistencies, many names, the AH0/schwa vs. full-vowel ambiguity, no POS tags for homographs) mean a curated correction layer is needed. CMUdict has no POS-tagged homograph entries, so a separate homograph table is required.

### Gaps
- I found no authoritative quantified audit of CMUdict stress errors in this session.
- I did not check the licenses of Open Dict Data per language file, or the license of Kestrel's lexicons (never released).

## Letter-to-sound for out-of-vocabulary words: deterministic methods, licenses and accuracy

### Takeaway
Two permissive deterministic options lead. Phonetisaurus (BSD-3-Clause) is a joint-n-gram WFST that is deterministic at inference: shortest path. Festival/Flite CART letter-to-sound trees use the MIT-like CMU/Edinburgh licenses. The 1976 NRL (Elovitz) rules are a US Navy report and probably public domain. Sequitur is GPL-2.0 and eSpeak NG rules are GPL-3.0-or-later, so both are excluded. On CMUdict, word error rates are about 42% for Festival trees, about 24-34% for Phonetisaurus depending on dictionary version, about 26% for Sequitur, and about 20% for transformer neural models. The neural gain over Phonetisaurus is only a few points of WER.

### Cited Findings
- AdolfVonKleist/Phonetisaurus: BSD-3-Clause; phonetisaurus-downloads: BSD-3-Clause — (GitHub API) [repo](https://github.com/AdolfVonKleist/Phonetisaurus)
- Phonetisaurus method: align the dictionary, train a joint n-gram model, compile the input word to an automaton, compose it with the model, and take the shortest path. It is built on OpenFst and BSD-licensed — [Novak et al., NLE 2016](https://www.cambridge.org/core/journals/natural-language-engineering/article/phonetisaurus-exploring-graphemetophoneme-conversion-with-joint-ngram-models-in-the-wfst-framework/F1160C3866842F0B707924EB30B8E753); [ASJ 2011](https://www.gavo.t.u-tokyo.ac.jp/~mine/paper/PDF/2011/ASJ_2-P-46_p221-222_t2011-3.pdf)
- Phonetisaurus's documented CMUdict training recipe uses mitlm for the n-gram step — [Phonetisaurus README](https://github.com/AdolfVonKleist/Phonetisaurus)
- In the CMUSphinx g2p-seq2seq benchmark, Phonetisaurus scored 24.4% WER on CMUdict PRONALSYL 2007 and 33.89% WER on the latest CMUdict (no stress). A 3-layer transformer scored 20.6% and 30.2% — [g2p-seq2seq](https://github.com/cmusphinx/g2p-seq2seq/)
- On CMUdict 0.7b, Sequitur G2P scored 6.12% PER and 25.71% WER, and a 6-layer transformer scored 4.60% PER and 19.88% WER — [Sun et al., arXiv 1904.03446](https://arxiv.org/pdf/1904.03446)
- In Yolchuyeva et al. 2020, a transformer scored 4.69% PER and 20.24% WER on CMUdict, against 4.81% PER and 25.13% WER for a CNN seq2seq model — [arXiv 2004.06338](https://arxiv.org/abs/2004.06338v1)
- sequitur-g2p: GPL-2.0 — (GitHub API) [repo](https://github.com/sequitur-g2p/sequitur-g2p)
- Festival CART LTS (Black, Lenzo and Pagel 1998): CMUdict scored 91.99% letters correct and 57.80% words correct. OALD, BRULEX and DE-CELEX scored higher — [Black et al. 1998](https://www.cstr.ed.ac.uk/downloads/publications/1998/Black_1998_a.pdf); [arXiv cmp-lg/9808010](https://arxiv.org/abs/cmp-lg/9808010)
- The companion Pagel, Lenzo and Black paper reports word accuracy including stress of 78% for OALD, 62% for CMU and 94% for BRULEX (a separate study, not directly comparable) — [search summary of Pagel et al. 1998](https://www.cs.cmu.edu/~awb/papers/ESCA98_lts/node8.html)
- festvox/flite: CMU license with the same four conditions as Festival (MIT-like). A few files in src/cg (MLPG, MLSA, VC from Nagoya/NAIST) carry separate permissive notices — [flite COPYING](https://github.com/festvox/flite/blob/master/COPYING)
- NRL rules: NRL Report 7948 (Elovitz, Johnson, McHugh, Shore, 21 Jan 1976), 329 rules, about 90% "correct pronunciations" (unit unclear in the snippet). The report is marked "Approved for public release: distribution unlimited" — [DTIC ADA021929](https://apps.dtic.mil/sti/pdfs/ADA021929.pdf). The journal version is IEEE Trans. ASSP-24(6), Dec 1976. Damper et al. evaluated the Elovitz rules against data-driven methods — [Damper et al., IOA](https://www.ioa.org.uk/system/files/proceedings/ri_damper_y_marchand_mj_adamson_k_gustafson_a_comparison_of_letter-to-sound_conversion_techniques_for.pdf)
- espeak-ng/espeak-ng: GPL-3.0 (README: "GPL version 3 or later"), which covers its dictionary and rule source files — (GitHub API) [README](https://github.com/espeak-ng/espeak-ng)
- Neural reference points only (excluded by scope): as-ideas/DeepPhonemizer MIT; Kyubyong/g2p (g2p_en) Apache-2.0; hexgrad/misaki Apache-2.0 (its README shows an optional espeak-ng fallback); NeuralVox/OpenPhonemizer BSD-3-Clause-Clear, archived (built to mimic espeak output; "no longer being maintained"); lingjzhu/CharsiuG2P MIT — (GitHub API) [OpenPhonemizer](https://github.com/NeuralVox/OpenPhonemizer); [misaki](https://github.com/hexgrad/misaki)
- rhasspy/gruut: MIT, archived (last push 2024-11). Its lexicon-based phonemizer covers several languages — (GitHub API) [gruut](https://github.com/rhasspy/gruut)
- SIGMORPHON 2021 (multilingual IPA): a Phonetisaurus+Sequitur majority-vote ensemble scored 41.72 WER, almost tied with a standalone transformer at 41.58 — [SIGMORPHON 2021 paper](https://aclanthology.org/2021.sigmorphon-1.16v2.pdf)

### Inferences
- For a deterministic MIT engine, Phonetisaurus-style joint n-gram FSTs are the most accurate permissive non-neural option. A trained model is a static FST, so inference is deterministic. Training can use OpenGrm NGram (Apache-2.0) instead of mitlm; I did not verify mitlm's license.
- Festival/Flite CART trees are smaller and faster but noticeably less accurate (about 58% words correct on CMUdict, against about 66-76% for joint n-grams by the WER figures above). They suit a tiny embedded fallback.
- Because over 135k common words come from the lexicon, LTS accuracy only affects out-of-vocabulary words (mostly names and neologisms). Lexicon coverage plus a good morphological decomposition (prefix/suffix stripping and compounds) likely matters more than the last few WER points.
- The NRL rules are a fallback of historical interest. Public-domain status is likely (a US government work under 17 U.S.C. §105) but unconfirmed; check the DTIC copy, not the IEEE reprint.
- The figures come from different CMUdict versions, stress settings and multi-pronunciation scoring conventions, so they are indicative only. No single paper compares all methods under identical conditions.

### Gaps
- I could not get the exact CMUdict WER table from Novak et al. 2016 (paywalled).
- I did not verify a public-domain declaration for the NRL rules.
- I did not find an independent accuracy number for Flite's shipped cmulex LTS.

## Homograph disambiguation and POS tagging with permissive, non-neural tools

### Takeaway
Permissive data and classic non-neural taggers exist. Google's WikipediaHomographData repository is Apache-2.0 (162 homographs, about 100 examples each). NLTK (Apache-2.0) provides an averaged-perceptron POS tagger, and spaCy is MIT. A deterministic engine would pair a small linear or CRF tagger with a homograph table keyed on POS, plus hand rules (Yarowsky-style decision lists).

### Cited Findings
- google-research-datasets/WikipediaHomographData: the LICENSE file is Apache-2.0. The README says "162 unique homographs and roughly 100 examples per homograph" — (GitHub API + LICENSE) [repo](https://github.com/google-research-datasets/WikipediaHomographData)
- nltk/nltk: Apache-2.0. nltk_data packages averaged_perceptron_tagger (eng/rus) models, with per-dataset licenses in DATASET-LICENSES.md — (GitHub API) [nltk](https://github.com/nltk/nltk); [nltk_data](https://github.com/nltk/nltk_data)
- explosion/spaCy: MIT — (GitHub API) [spaCy](https://github.com/explosion/spaCy)
- gruut uses python-crfsuite (CRF) for some disambiguation and its lexicons support "word roles" (for example a POS-keyed pronunciation) — [gruut README](https://github.com/rhasspy/gruut)
- stanfordnlp/stanza: NOASSERTION on GitHub (neural, excluded by scope) — (GitHub API)

### Inferences
- The homograph examples are Wikipedia sentences. Although the repository says Apache-2.0, the underlying text is from Wikipedia (CC BY-SA). Using them to train or evaluate rules is low risk; redistributing the sentences is the riskier case.
- An averaged-perceptron tagger is a linear model, not a neural network, and inference is deterministic. It fits the no-neural-network constraint if the user accepts statistical non-neural models. If "deterministic" means hand-written rules only, a Brill-style transformation tagger or POS-pattern rules (as in Festival or MITalk) are the fallback.
- The training corpus of the NLTK model (Penn Treebank / WSJ) has its own license (LDC). Check DATASET-LICENSES.md before shipping weights.

### Gaps
- I did not find accuracy numbers for rule-based homograph disambiguation on the WikipediaHomograph set.
- I did not confirm the exact license of the averaged_perceptron_tagger_eng weights.

## Prosody: rule-based intonation and duration models, and prosody at fast rates

### Takeaway
All the classic rule-based models are published science and can be reimplemented freely: Klatt/MITalk duration rules, Pierrehumbert/ToBI tone targets, the Fujisaki command-response model, and eSpeak's tune model (prehead, head, nucleus, tail). Only code is copyrighted: eSpeak NG's intonation data files are GPL. DECtalk's leaked source has no license grant, and MaryTTS is LGPL-3.0, so none of their code should be copied. For screen readers, prosody must hold up at very high rates, where Klatt's minimum-duration term is the key mechanism.

### Cited Findings
- Klatt duration model: DUR = MINDUR + (INHDUR − MINDUR) × PRCNT. PRCNT starts at 100% and each applicable rule scales it, and each phoneme has a fixed inherent and minimum duration — [Klatt 1987 review](https://sail.usc.edu/~lgoldste/Ling582/Week%2013/Klatt1987.pdf); [Klatt ICPhS 1979](https://www.coli.uni-saarland.de/Phonetics/icphs/ICPhS1979/p9.2_290.pdf)
- Example rule factors from a summary of the MITalk rules: non-phrase-final syllabic segments ×0.6; phrase-final postvocalic liquids and nasals ×1.4; non-word-final ×0.85; polysyllabic shortening ×0.8; non-initial consonants ×0.85; for unstressed segments MINDUR is halved. Conventions (0.6 vs. "60") differ between sources and should be checked against the book — [US patent 5592585 summary](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/5592585); [Klatt 1987](https://sail.usc.edu/~lgoldste/Ling582/Week%2013/Klatt1987.pdf)
- Klatt added the incompressible minimum duration because a constant-percentage model over-predicted combined shortening effects — [Tuerk & Robinson, IOA](https://www.ioa.org.uk/system/files/publications/CM%20TUERK%20AJ%20ROBINSON%20A%20MULTIPLE%20SPEAKER%20PHONEME%20DURATION%20MODEL.pdf)
- eSpeak NG intonation: a "tune" is applied per clause by punctuation (full stop, comma, question, exclamation). The clause has a prehead, head, nucleus (the last stressed syllable) and tail. The tune commands are prehead, headenv, head, headextend, nucleus, nucleus0, onset, headlast — [eSpeak NG docs/intonation.md](https://github.com/espeak-ng/espeak-ng/blob/master/docs/intonation.md)
- MBROLA: AGPL-3.0; MaryTTS: GitHub NOASSERTION (LGPL-3.0 per project docs, not verified here) — (GitHub API) [MBROLA](https://github.com/numediart/MBROLA)
- DECtalk: the source was shared by its developer, the late Edward Bruckert, on a mailing list in 2015. The GitHub repository shows NOASSERTION, and its README states no license — [dectalk README](https://github.com/dectalk/dectalk)
- Fast-rate listening: blind and low-vision listeners had higher listening rates than sighted participants, attributed to early exposure to fast synthetic speech (CHI 2018) — [Bragg et al. CHI 2018](https://wildlab.cs.washington.edu/Publications_files/Bragg_CHI2018.pdf)
- Intelligibility of accelerated synthetic speech falls linearly with rate, even for experienced blind listeners — [Illinois](https://experts.illinois.edu/en/publications/limits-of-intelligibility-of-accelerated-synthesized-speech-by-in/)
- A Google study notes that there have been almost no studies specifically on screen-reader users' TTS preferences — [Interspeech 2016](https://www.isca-archive.org/interspeech_2016/podsiado16_interspeech.pdf)

### Inferences
- Plan: Klatt-style durations (a per-phone INHDUR/MINDUR table plus about 10 rules) with an eSpeak-like or ToBI-lite tune per clause type. The models are deterministic, tiny and well documented. Implement them from the papers; do not copy eSpeak's `phsource/intonation` data.
- At fast rates, scale (INHDUR − MINDUR) toward 0 rather than scaling durations uniformly. Vowels then compress more than consonant bursts, which keeps consonants intelligible. Reduce the pitch range and drop minor phrase breaks as rate goes up. This is a design inference from the Klatt model and the CHI findings, not a measured result.
- DECtalk's intonation rules are documented in the literature (e.g. Klatt 1987), but its code is not legally reusable.

### Gaps
- I did not obtain the full MITalk book tables (INHDUR/MINDUR per phone). They are needed for implementation and can be checked against Klatt 1979/1987.
- I did not research Fujisaki or Pierrehumbert model parameters, or CART duration model accuracy, in depth in this session.
- I found no published eSpeak vs. DECtalk preference data among screen-reader users.

## Multilingual: permissive lexicons and rules beyond English

### Takeaway
Permissive multilingual G2P is thin. gruut (MIT, archived) has lexicons for several European languages. WikiPron covers hundreds of languages, but its data is CC BY-SA. Festival's LTS method has been shown on French (BRULEX) and German (DE-CELEX), but those lexicons have their own licenses. eSpeak NG's rules for 100+ languages are GPL. For many languages, hand-written LTS rules or Phonetisaurus models trained on CC BY-SA Wiktionary data are the realistic path.

### Cited Findings
- eSpeak NG supports "more than 100 languages and accents", all under GPL-3.0-or-later — [eSpeak NG README](https://github.com/espeak-ng/espeak-ng)
- WikiPron: about 2.5M pairs across many languages; data under Wiktionary's own terms — [WikiPron](https://github.com/CUNY-CL/wikipron)
- ipa-dict (MIT repository) includes per-language files, at least one of which (German) is CC BY-SA — [ipa-dict](https://github.com/open-dict-data/ipa-dict)
- gruut supports English plus several other languages; the num2words fork adds Arabic, Farsi, Swedish and Swahili for numbers — [gruut README](https://github.com/rhasspy/gruut)
- NeMo-text-processing has TN grammars for multiple languages under Apache-2.0 — [repo](https://github.com/NVIDIA/NeMo-text-processing)
- Festival LTS results on BRULEX: 94% word accuracy (Pagel et al.); on DE-CELEX, higher than CMUdict (Black et al.) — [Black et al. 1998](https://arxiv.org/abs/cmp-lg/9808010)

### Inferences
- Languages with shallow orthography (Spanish, Italian, Finnish and others) can be handled by small hand-written rule sets. Write them from published phonology, not from eSpeak files.
- Wiktionary data is a good training or test source under CC BY-SA. A trained FST model is arguably a derived work of that data, so ship such models as a separately licensed data package.

### Gaps
- I did not catalogue per-language licenses in ipa-dict or gruut's lexicons.
- I did not check CLDR spell-out rules (RBNF) as a permissive number-verbalization source, though ICU/CLDR is likely Unicode-3.0.

## Legal issue: eSpeak NG is GPL-3.0. How do MIT projects avoid it?

### Takeaway
Piper is the cautionary case. rhasspy/piper was MIT and called eSpeak through a separate library. It was archived, and its successor OHF-Voice/piper1-gpl is GPL-3.0 and embeds espeak-ng directly. MIT projects avoid eSpeak by using a lexicon plus a permissive G2P model (misaki, OpenPhonemizer, DeepPhonemizer, all neural), by making eSpeak an optional user-installed fallback (misaki), or by using rule or FST LTS (Phonetisaurus, Flite). For this engine the clean route is CMUdict + Moby + Phonetisaurus/Flite-style LTS. Never link, bundle or port eSpeak code or data.

### Cited Findings
- espeak-ng: GPL-3.0-or-later — [README](https://github.com/espeak-ng/espeak-ng)
- rhasspy/piper: MIT, archived; OHF-Voice/piper1-gpl: GPL-3.0, active — (GitHub API) [rhasspy/piper](https://github.com/rhasspy/piper); [piper1-gpl](https://github.com/OHF-Voice/piper1-gpl)
- The piper1-gpl release notes list embedding espeak-ng (instead of the separate piper-phonemize library) and changing the license to GPLv3 as part of the same release. No official reason is stated — [piper1-gpl releases](https://github.com/OHF-Voice/piper1-gpl/releases)
- rhasspy/espeak-phonemizer: GPL-3.0; bootphon/phonemizer (the common Python wrapper): GPL-3.0 — (GitHub API) [phonemizer](https://github.com/bootphon/phonemizer)
- misaki's README shows espeak as an opt-in fallback (`fallback=None` by default) — [misaki](https://github.com/hexgrad/misaki)
- OpenPhonemizer was built "to replicate the espeak Phonemizer while remaining permissively-licensed". Its GPL parts live in a separate repository — [OpenPhonemizer](https://github.com/NeuralVox/OpenPhonemizer)
- MIT/Apache TTS projects in this space: KittenTTS Apache-2.0, kokoro-onnx MIT, sherpa-onnx Apache-2.0 — (GitHub API)

### Inferences
- Whether calling an espeak-ng subprocess or using dynamic linking creates a derivative work is a contested GPL question. The piper1-gpl relicensing shows that maintainers treat embedding as triggering GPL. A deterministic MIT engine should have zero eSpeak dependency, not even an optional one, so the license is never ambiguous.
- Note that models trained on eSpeak output (OpenPhonemizer) carry a contested provenance question as well. They are neural anyway, so they are excluded here.
- Other copyleft components to avoid: Sequitur (GPL-2.0), num2words (LGPL-2.1), MBROLA (AGPL-3.0), MaryTTS (LGPL-3.0), Unisyn (non-commercial), DECtalk source (no license).

### Gaps
- I did not find an official statement from OHF-Voice explaining why they relicensed.
- No legal opinion was obtained. The above is not legal advice.
