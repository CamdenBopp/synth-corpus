# Licensing landscape for an MIT-licensed, deterministic (non-neural) TTS engine

Not legal advice. Checked 2026-12-07. Licenses marked "GitHub API" come from `gh api repos/<repo>` (`license.spdx_id`) or from reading the repo's LICENSE/COPYING file directly through the API on this date. Scope note: the coordinator narrowed scope mid-task. The engine is purely deterministic (no neural nets), so corpora matter for recording, diphone extraction, formant measurement and deriving rule tables, not model training. I dropped the questions about trained-weight licensing; the neural engines stay in the matrix only as license context.

## Q1. Exact licenses of existing engines (license matrix)

### Takeaway
Very little prior art is cleanly reusable under MIT. You can take code from Flite, Festival, CMU-derived Mimic 1, WORLD (BSD-3), SPTK (Apache-2.0), CMUdict (BSD-2) and, as of 2026, TGSpeechBox's MIT formant engine (NV Access relicensed its portion in writing). Everything in the eSpeak NG family is GPL-3.0-or-later, and that includes its Klatt code and its copy of NV Speech Player. DECtalk and SAM have no usable license at all.

### Cited findings

| Engine / component | License (SPDX or description) | Usable in MIT project? | Source |
|---|---|---|---|
| eSpeak NG (code, dictionaries, phoneme tables) | GPL-3.0 (GPL-3.0-or-later per file headers); repo also ships COPYING.APACHE, COPYING.BSD2, COPYING.UCD for some bundled files | No (copyleft) | [espeak-ng/espeak-ng](https://github.com/espeak-ng/espeak-ng) (GitHub API) |
| eSpeak NG `klatt.c` | GPL-3.0-or-later; "Based on a re-implementation by (c) 1993,94 Jon Iles and Nick Ing-Simmons of the Klatt cascade-parallel formant synthesizer" | No | [klatt.c header](https://github.com/espeak-ng/espeak-ng/blob/master/src/libespeak-ng/klatt.c) |
| eSpeak NG's bundled `src/speechPlayer` | GPL-3.0-or-later headers, "Copyright 2014 NV Access Limited", "Based on klsyn-88" | No | [speechWaveGenerator.cpp](https://github.com/espeak-ng/espeak-ng/blob/master/src/speechPlayer/src/speechWaveGenerator.cpp) |
| nvaccess/espeak-ng (NVDA's fork) | GPL-3.0 | No | [nvaccess/espeak-ng](https://github.com/nvaccess/espeak-ng) (GitHub API) |
| espeak-ng pcaudiolib | GPL-3.0 | No | [espeak-ng/pcaudiolib](https://github.com/espeak-ng/pcaudiolib) (GitHub API) |
| NV Speech Player (upstream, unmaintained since 2021) | GPL-2.0 ("covered by the GNU General Public License (Version 2)") | No | [nvaccess/nvSpeechPlayer readme](https://github.com/nvaccess/nvSpeechPlayer) |
| TGSpeechBox (NV Speech Player fork, Klatt-style formant engine plus LF glottal model) | MIT for core DSP (`src/`) and the IPA-to-PCM tool. Binaries that statically link eSpeak NG (Android, iOS/macOS AU, SAPI5) are GPL-3.0. | Yes for the MIT core, but see the residual data risk in Q4 | [TGSpeechBox readme and LICENSE](https://github.com/tgeczy/TGSpeechBox) |
| TGSpeechBox relicensing basis | The maintainer says that in Feb 2026 NV Access gave written permission to release the portions it owns under MIT or Apache-2.0, as long as its copyright notices stay. The permission covers this fork only. | Documented in maintainer statement, not an NV Access public statement | [TGSpeechBox issue #228](https://github.com/tgeczy/TGSpeechBox/issues/228) (comments 2026-12-05/06) |
| Flite (CMU) | Custom BSD-like (CMU/LTI). The core is BSD-like and "GPL code is only included as part of the build process and does not taint any of the run-time code". GitHub reports NOASSERTION. | Yes, keep notices | [festvox/flite COPYING](https://github.com/festvox/flite/blob/master/COPYING) |
| Festival (Edinburgh CSTR) | Custom permissive, MIT-like plus conditions: "Any modifications must be clearly marked", "Original authors' names are not deleted", no endorsement. GitHub reports NOASSERTION. | Yes with conditions; the modification-marking clause is stricter than MIT | [festvox/festival COPYING](https://github.com/festvox/festival/blob/master/COPYING) |
| Mimic 1 (Mycroft, Flite fork) | Debian-format COPYING: "Mimic is available under permissive BSD-like licenses", per-file | Yes, per-file check needed | [MycroftAI/mimic1 COPYING](https://github.com/MycroftAI/mimic1) |
| Mimic 3 (Mycroft, neural) | AGPL-3.0 | No | [MycroftAI/mimic3](https://github.com/MycroftAI/mimic3) (GitHub API) |
| MaryTTS | LGPL-3.0 (LICENSE.md, dated 26 Jan 2014); bundles other components with their own licenses | Not as MIT source; dynamic linking only | [marytts/marytts LICENSE.md](https://github.com/marytts/marytts) |
| MBROLA engine | AGPL-3.0 | No | [numediart/MBROLA](https://github.com/numediart/MBROLA) (GitHub API) |
| MBROLA voices | Custom: use "for synthesizing speech with and only with MBROLA program"; "may not be sold or incorporated into any product which is sold without prior permission"; per-voice license.txt | No (non-free, tied to MBROLA) | [MBROLA-voices LICENSE.md](https://github.com/numediart/MBROLA-voices/blob/master/LICENSE.md) |
| WORLD vocoder (M. Morise) | BSD-3-Clause text (GitHub reports NOASSERTION) | Yes | [mmorise/World LICENSE.txt](https://github.com/mmorise/World) |
| SPTK | Apache-2.0 | Yes. Apache-2.0 code can go into an MIT-licensed project, but its NOTICE and patent terms come along with it. | [sp-nitech/SPTK](https://github.com/sp-nitech/SPTK) (GitHub API) |
| RHVoice | GPL-2.0 (GitHub API) | No | [RHVoice/RHVoice](https://github.com/RHVoice/RHVoice) |
| Gnuspeech (articulatory TRM) | Ports are GPL-3.0 (gnuspeech_sa, gnuspeech_trm); the original nygard/GnuSpeech reports NOASSERTION | No | [mym-br/gnuspeech_sa](https://github.com/mym-br/gnuspeech_sa), [astoeckel/gnuspeech_trm](https://github.com/astoeckel/gnuspeech_trm) (GitHub API) |
| rhdunn/klatt (Klatt implementation) | GPL-3.0 | No | [rhdunn/klatt](https://github.com/rhdunn/klatt) (GitHub API) |
| rsynth | rsynth-nvda is GPL-3.0; the OS2World and Perl repos declare no license | Unclear (see Gaps) | [dengopaiv/rsynth-nvda](https://github.com/dengopaiv/rsynth-nvda) (GitHub API search) |
| Piper (old) | MIT; repo archived, last push 2025-08-26 | Code is MIT but it depended on GPL espeak-ng (via piper-phonemize) at runtime | [rhasspy/piper](https://github.com/rhasspy/piper) (GitHub API) |
| piper1-gpl (OHF-Voice, active) | GPL-3.0. The release notes list "Embed espeak-ng directly" and "Change license to GPLv3" in the same release, and no official rationale is stated. | No | [OHF-Voice/piper1-gpl releases](https://github.com/OHF-Voice/piper1-gpl/releases); [promptquorum review](https://www.promptquorum.com/power-local-llm/piper-tts-review) |
| Coqui TTS toolkit | MPL-2.0 (original repo, last push 2024-08; Idiap fork also MPL-2.0) | File-level copyleft; avoid copying files into MIT tree | [coqui-ai/TTS](https://github.com/coqui-ai/TTS), [idiap/coqui-ai-TTS](https://github.com/idiap/coqui-ai-TTS) (GitHub API) |
| XTTS weights | Coqui Public Model License 1.0.0, non-commercial. No commercial license path since Coqui closed (sources disagree on Dec 2023 vs Jan 2024). | No | [XTTS-v1 LICENSE](https://huggingface.co/coqui/XTTS-v1/raw/main/LICENSE); [HF discussion](https://huggingface.co/coqui/XTTS-v2/discussions/65) |
| Kokoro-82M | Apache-2.0 weights; the model card says it was trained on "permissive/non-copyrighted audio data" | Irrelevant to non-neural engine | [hexgrad/Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) |
| misaki (Kokoro G2P) | Apache-2.0 | Yes | [hexgrad/misaki](https://github.com/hexgrad/misaki) (GitHub API) |
| kokoro-onnx | MIT | n/a | [thewh1teagle/kokoro-onnx](https://github.com/thewh1teagle/kokoro-onnx) (GitHub API) |
| sherpa-onnx | Apache-2.0 | n/a (neural runtime) | [k2-fsa/sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (GitHub API) |
| phonemizer (bootphon) | GPL-3.0 | No | [bootphon/phonemizer](https://github.com/bootphon/phonemizer) (GitHub API) |
| CMUdict (lexicon) | BSD-2-Clause-style; "The contents of this file are deemed to be source code" | Yes | [cmusphinx/cmudict LICENSE](https://github.com/cmusphinx/cmudict) |
| DECtalk | LICENCE file in the repo is the Fonix proprietary notice: "proprietary to and embodies the confidential technology of FONIX Corporation. Possession, use, or copying ... authorized only pursuant to a valid written license from FONIX" | No. Do not read or use. | [dectalk/dectalk LICENCE](https://github.com/dectalk/dectalk) |
| SAM (s-macke C port) | No license. The README says it is reverse-engineered from the 1982 Don't Ask Software product (now SoftVoice, Inc.) and "I cannot put my code under any specific open source software license"; it appeals to fair use. | No | [s-macke/SAM README](https://github.com/s-macke/SAM) |
| SAM (discordier JS port) | No license declared | No | [discordier/sam](https://github.com/discordier/sam) (GitHub API) |
| NVDA itself | GitHub reports NOASSERTION. NVDA is GPL-2.0 (from memory, not verified this session). | Integration only via add-on API | [nvaccess/nvda](https://github.com/nvaccess/nvda) |

DECtalk provenance and ownership:
- The GitHub repo says the code was shared by its original developer, the late Edward Bruckert, on the DECtalk mailing list in Oct/Nov 2015, then preserved on datajake.braillescreen.net; "Another developer also added more code in 09/2022" — [dectalk README](https://github.com/dectalk/dectalk/blob/develop/README.md)
- The IP chain: DEC → (SMART Modular, Force Computers) → sold to Fonix Speech, Inc. in Dec 2001, now SpeechFX, Inc. The copyright lines in LICENCE match: SMART Modular 1999, FORCE 2000-01, FONIX 2002-03 — [Wikipedia: SpeechFX](https://Www.Wikipedia.org/wiki/SpeechFX); [dectalk LICENCE](https://github.com/dectalk/dectalk)
- An NVDA users list participant calls it a "gray area" that may be legal in some countries but not others. That is one forum opinion, not legal analysis — [nvda-users thread](https://groups.google.com/a/nvaccess.org/g/nvda-users/c/naOSxZr4pps)

### Inferences
- The license on the DECtalk repo is itself an "all rights reserved, confidential" notice. A former employee posting code is not a grant from the rights holder (SpeechFX). Treat it as contaminating: anyone who has studied that source should not write the MIT engine's equivalent modules (clean-room discipline). The same caution applies to SAM.
- Flite and Festival are the strongest permissive code bases for text normalization, lexicon/LTS and the CART/letter-to-sound machinery. Festival's "modifications must be clearly marked" clause is more than MIT asks. Keep those files under their own notice in a `third_party/` tree rather than relabeling them MIT.
- TGSpeechBox is the only actively maintained Klatt-family formant engine with an MIT core (as of Dec 2026). Its MIT status rests on a private written permission from NV Access, reported by the maintainer. Before you vendor it, ask NV Access or the maintainer for a copy or a public confirmation.

### Gaps
- HTS (HMM-based Speech Synthesis System) and hts_engine API: I believe they are Modified BSD, but I could not fetch the official site this session. Unverified.
- rsynth: the original rsynth (Nick Ing-Simmons, early 1990s) is widely described as public domain, and some files are derived from the Klatt-model work of Jon Iles. No authoritative license text was found. The "klatt.3.04" ancestor's license is also unverified. Treat both as unknown until the original tarball's notice is read.
- Gnuspeech original (Trillium/GNU): the original nygard repo shows NOASSERTION. GNU project status implies GPL, but I did not verify it.
- No official piper1-gpl statement explains the GPL switch. The espeak-ng embedding is the likely reason but is inferred.
- RHVoice: GitHub reports GPL-2.0. Some component libraries may be LGPL; per-file check not done.

## Q2. Speech corpora for recording and analysis (diphone DBs, formant measurement, rule derivation)

### Takeaway
Public-domain LJSpeech and CMU ARCTIC (free for any purpose, BSD-like) are the cleanest English sources for analysis and for shipping derived data. CC-BY-4.0 corpora (VCTK, LibriTTS, LibriTTS-R, Hi-Fi TTS, Emilia-YODAS) are usable if attribution travels with any redistributed derivative. Avoid Expresso, full Emilia (both NC) and LDC corpora such as TIMIT. For a shipped diphone voice, the cleanest path is to record your own speaker under a written release.

### Cited findings
- LJSpeech 1.1: "License: Public Domain"; 13,100 clips, about 24 h, single speaker. The texts were published 1884-1964 and are public domain, and the audio was recorded in 2016-17 by LibriVox "and is also in the public domain" — [LJ Speech Dataset](https://keithito.com/LJ-Speech-Dataset/)
- CMU ARCTIC: COPYING says "This voice is free for use for any purpose (commercial or otherwise)" under CMU 2003 terms: retain notice, "Any modifications must be clearly marked", keep authors' names. About 1150 utterances from out-of-copyright Project Gutenberg texts, with US male (bdl) and female (slt) and accented speakers. It was designed for unit-selection voice building — [festvox.org cmu_arctic COPYING](http://festvox.org/cmu_arctic/cmu_arctic/cmu_us_slt_arctic/COPYING); [CMU ARCTIC page](http://www.festvox.org/cmu_arctic/)
- VCTK (Edinburgh DataShare 10283/3443): license_text.txt is CC BY 4.0 — [VCTK license_text.txt](https://datashare.ed.ac.uk/bitstream/handle/10283/3443/license_text.txt)
- LibriTTS (SLR60): CC BY 4.0 — [OpenSLR 60](https://www.openslr.org/60/)
- LibriTTS-R (SLR141): CC BY 4.0 — [OpenSLR 141](https://www.openslr.org/141/)
- Hi-Fi TTS (SLR109): CC BY 4.0 — [OpenSLR 109](https://www.openslr.org/109/)
- Expresso (Meta): "distributed under the CC BY-NC 4.0 license" — [Expresso page](https://speechbot.github.io/expresso/)
- Emilia: the original 101k-hour Emilia is CC BY-NC 4.0, and the Emilia-YODAS subset is CC BY 4.0. A maintainer said YODAS-only use "should be fine for commercial use". The HF top-level tag says cc-by-4.0, which conflicts with the NC part, and both subsets are gated — [amphion/Emilia-Dataset](https://huggingface.co/datasets/amphion/Emilia-Dataset); [discussion #13](https://huggingface.co/datasets/amphion/Emilia-Dataset/discussions/13)
- Kokoro's model card names two small CC-BY sources it used (Koniwa tnc CC BY 3.0, SIWIS CC BY 4.0). This is an example of a project that tracks per-dataset licenses — [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M)
- MBROLA voice databases are licensed only for use with MBROLA and cannot go into sold products without permission. You cannot convert them for use in your own engine — [MBROLA-voices LICENSE.md](https://github.com/numediart/MBROLA-voices/blob/master/LICENSE.md)

### Inferences
- Analysis-only use (measuring formants, fitting duration or intonation rules) produces facts and parameter tables. These are weakly protected by copyright, and a CC-BY license is generous anyway. Diphone units cut from a corpus are excerpts of the recording itself, so shipping them is redistribution and the corpus license follows them: CC-BY means attribution in the voice package, and ARCTIC means keeping CMU's notice and marking modifications.
- Shipping a voice package under CC-BY or ARCTIC terms while the code stays MIT is normal practice (code and data licensed separately). Don't relabel the data "MIT".
- Speaker likeness (right of publicity, plus newer voice-likeness laws in some US states and the EU) is a separate axis from copyright. A copyright license on the recordings does not obviously waive the speaker's personality rights, and a recognizable voice of a real person (LJSpeech's reader, ARCTIC's bdl/slt) shipped as a product voice carries some residual risk. A self-recorded speaker with a signed release that covers synthetic-voice use removes it. I did not research the specific statutes this session (see Gaps).

### Gaps
- Common Voice: CC0 per my prior knowledge. Not verified this session. It is also low-quality for diphone work (crowd mics).
- Specific voice-likeness statutes (e.g. Tennessee ELVIS Act 2024, California AB 2602/1836, NO FAKES Act status in Dec 2026) were not checked.
- Hillenbrand 1995 vowel formant data, Peterson-Barney 1952 and other formant-measurement datasets: licenses not checked. Measured numbers from published papers are likely uncopyrightable facts, but that is unverified.
- TIMIT (LDC93S1) is under an LDC license, not redistributable (from memory, not verified).

## Q2b. LJSpeech in depth (primary corpus for macOS system voices) and other PD/CC0 single-speaker English corpora

Scope note: per the second coordinator update, the project is a toolkit for building macOS system voices from public-domain audio, with LJSpeech as the primary corpus.

### Takeaway
On copyright, LJSpeech is about as clean as a speech corpus gets. Keith Ito dedicates all text, audio and annotations to the public domain, and the underlying LibriVox recordings are public domain by LibriVox policy, with use allowed "however they wish (even to sell them)" and no credit required. The residual risks are not copyright. They are (a) voice likeness/right of publicity, because Linda Johnson is a real, identifiable person and I found no record that she consented to synthetic-voice use, and (b) small non-US copyright edge cases in the source texts. No other English public-domain single-speaker corpus matches LJSpeech's size and curation. Alternatives are either BSD-style (M-AILABS) or CC BY 4.0 (Hi-Fi TTS single speakers), or you build your own from a prolific LibriVox reader.

### Cited findings
LJSpeech facts and license (primary source: Keith Ito's page):
- Version 1.1: 13,100 clips, 225,715 words, 13,821 distinct words, total 23:55:17, mean clip 6.57 s (1.11 to 10.10 s). Audio is 16-bit mono PCM WAV at 22,050 Hz — [LJ Speech Dataset](https://keithito.com/LJ-Speech-Dataset/)
- The page warns: "The original LibriVox recordings were distributed as 128 kbps MP3 files. As a result, they may contain artifacts introduced by the MP3 encoding." Clips were "segmented automatically based on silences", and the text was matched manually with a QA pass — [LJ Speech Dataset](https://keithito.com/LJ-Speech-Dataset/)
- License wording: the page says the dataset "is in the public domain in the US (and most likely other countries as well). There are no restrictions on its use", and it links to LibriVox's public-domain page. Credits say "All text, audio, and annotations are in the public domain" and "you may use it without attribution". It adds a non-binding request: "use this dataset for good and not evil" — [LJ Speech Dataset](https://keithito.com/LJ-Speech-Dataset/)
- Source works: Morris et al., Arts and Crafts Essays (1893); Griffiths, The Chronicles of Newgate Vol. 2 (1884); Roosevelt, Fireside Chats (1933-42); Harland, Cookery for Beginners (1893); Rolt-Wheeler, The Science-History of the Universe Vol. 5: Biology (1910); Banks, The Seven Wonders of the Ancient World (1916); Report of the President's Commission on the Assassination of President Kennedy (1964). "Recordings by Linda Johnson from LibriVox. Alignment and annotation by Keith Ito." — [LJ Speech Dataset](https://keithito.com/LJ-Speech-Dataset/)
- The Hugging Face mirror tags the license `unlicense` and repeats the public-domain wording. A third-party card (audeering) lists CC0-1.0. These are mirrors' labels, not the author's own instrument — [keithito/lj_speech card](https://huggingface.co/datasets/keithito/lj_speech/raw/main/README.md); [audeering card](https://audeering.github.io/audbcards/audb-public/ljspeech.html)

LibriVox's public-domain dedication (primary source):
- "LibriVox records only texts that are in the public domain (in the USA ...), and all our recordings are public domain (definitely in the USA, and maybe in your country as well ...). This means anyone can use all our recordings however they wish (even to sell them)." — [LibriVox: Public Domain page (Wayback 2025 snapshot)](https://web.archive.org/web/2025/https://librivox.org/pages/public-domain/) (live page timed out this session)
- LibriVox wiki: LibriVox "asks volunteers to make audio recordings of that text, and then releases the resulting audio back into the public domain". People may use recordings for profit or remix them, and "they do not need to give credit to the individual reader". The wiki lists commercial uses it knows of (sold CDs, music remixes) — [LibriVox wiki: Copyright and Public Domain (Wayback)](https://web.archive.org/web/2025/https://wiki.librivox.org/index.php/Copyright_and_Public_Domain)
- Non-US caveat from the same wiki: "We do not, and can't, ensure that these texts are public domain outside the United States. It is the responsibility of each reader and listener to determine whether a particular text is public domain in the country in which he or she resides" — [LibriVox wiki (Wayback)](https://web.archive.org/web/2025/https://wiki.librivox.org/index.php/Copyright_and_Public_Domain)

Linda Johnson, consent and likeness:
- I found no public statement from Linda Johnson about TTS or voice-synthesis use, and no consent record. A July 2023 Hugging Face forum post raised the worry that LibriVox-derived TTS sets involve "using someone's voice without expressed consent". The thread got no replies and quotes no LibriVox policy — [HF forum: Policy for LibriVox audio data](https://discuss.huggingface.co/t/policy-for-librivox-audio-data/46707)
- A LibriVox forum post says suspected artificial (synthetic) recordings submitted to LibriVox can be reported to admins for review. This covers LibriVox's own catalog, not downstream use of its recordings — [LibriVox forum](https://forum.librivox.org/viewtopic.php?p=1940025) (summary from search result; I did not read the page in full)
- Federal NO FAKES Act (S.4591, 119th Congress), as of Dec 2026: revised and reintroduced May 2026, advanced unanimously by Senate Judiciary in June 2026 (sources say June 18 or June 26), placed on the Senate calendar. It is not law. It would create a federal right for every individual, celebrity or private citizen, to control digital replicas of their voice and likeness. Penalties are $5,000 per work for individuals and $25,000 for companies, with notice-and-takedown liability for platforms, First Amendment carve-outs, and preemption of future state laws. One firm reads it as not preempting Tennessee's ELVIS Act — [Blackburn press release, May 2026](https://blackburn.senate.gov/2026/5/technology/blackburn-coons-salazar-dean-colleagues-introduce-revised-version-of-no-fakes-act); [S.4591 reported text, govinfo](https://govinfo.gov/content/pkg/BILLS-119s4591rs/xhtml/BILLS-119s4591rs.html); [Holland & Knight, June 22 2026](https://hklaw.com/en/insights/publications/2026/06/senate-judiciary-committee-advances-legislation-to-protect-name); [CMS](https://cms.law/en/gbr/publication/the-war-on-digital-replicas-the-no-fakes-act-advances)

Other public-domain, CC0 or near-PD single-speaker English corpora:

| Corpus | License | Speakers / hours | Notes | Source |
|---|---|---|---|---|
| LJSpeech 1.1 | Public domain (Ito plus LibriVox) | 1 female (Linda Johnson), 23.9 h | 22.05 kHz from 128 kbps MP3 | [keithito.com](https://keithito.com/LJ-Speech-Dataset/) |
| M-AILABS (en_US / en_UK) | BSD-2-style data license (retain notice, no endorsement). The underlying LibriVox audio is PD, except the Ukrainian portion, which is ML-only. The 2020 notice says "Any license restrictions you may find in downloaded data is removed herewith". | English is about 102 h across 3 speakers (2 F, 1 M), so each is a usable single-speaker set | Also LibriVox-derived. The original host has been unstable. | [imdatceleste/m-ailabs-dataset](https://www.github.com/imdatceleste/m-ailabs-dataset); hours from [MLS/HiFi paper table via search](https://arxiv.org/pdf/2104.01497v3.pdf) |
| Hi-Fi TTS (SLR109) | CC BY 4.0, attribution needed. The source audio is LibriVox PD. | 10 speakers, 291.6 h total, at least 17 h each | Higher-bandwidth audio than LJSpeech. Picking one speaker gives a single-speaker set. | [OpenSLR 109](https://www.openslr.org/109/); [Hi-Fi TTS paper](https://arxiv.org/pdf/2104.01497v3.pdf) |
| CMU ARCTIC (bdl, slt, etc.) | CMU free-for-any-purpose (BSD-like, mark modifications) | About 1 h per speaker, 1132 phonetically balanced prompts | Built for unit selection and diphone work, which makes it ideal for analysis | [festvox.org](http://www.festvox.org/cmu_arctic/) |
| Build-your-own from LibriVox | Public domain per LibriVox | Depends on reader; prolific readers have tens to hundreds of hours | This is exactly how LJSpeech, M-AILABS and Hi-Fi TTS were made. Use only US-PD texts, and prefer readers who uploaded higher-bitrate originals. | [LibriVox wiki (Wayback)](https://web.archive.org/web/2025/https://wiki.librivox.org/index.php/Copyright_and_Public_Domain) |
| Blizzard 2013 (Catherine Byers, LibriVox-style audiobooks) | Non-commercial license | 1 speaker, over 300 h | Not usable for a redistributable voice | [Hi-Fi TTS paper related-work, via search](https://ar5iv.labs.arxiv.org/html/2104.01497) |

### Inferences
- Copyright on LJSpeech audio is settled in the US. Ito's statement plus LibriVox's dedication are two independent primary sources, and both explicitly allow commercial use without credit. Shipping LJSpeech-derived diphones or units inside a macOS voice needs no attribution. Crediting "Linda Johnson / LibriVox / Keith Ito" anyway is good practice and costs nothing.
- Non-US text copyright is a minor edge. The recordings embody the texts, and some authors' life+70 terms may not have expired everywhere. Francis Rolt-Wheeler is the one to check: I believe he died around 1960, which would mean protection in life+70 countries until about the end of 2030, but I did not verify that date. US federal works (the Warren Commission Report, possibly FDR's speeches) are PD in the US but not automatically abroad. For a concatenative voice that chops speech into diphones, reconstructing the literary text is impossible, so practical risk is negligible. Shipping LJSpeech's transcripts or full clips is a slightly different matter.
- The real risk is likeness. LJSpeech is the most-used TTS corpus in the world, so "the LJSpeech voice" is recognizable to the TTS community and arguably identifies a real private person. A public-domain dedication of a recording is a copyright act, and it does not obviously waive her right of publicity. Under the NO FAKES Act as reported (if enacted) and existing state laws (Tennessee ELVIS Act and others), a system voice that "sounds like Linda Johnson" could be argued to be a digital replica. A diphone or formant-resynthesized voice that is clearly synthetic, not marketed under her name or as "her voice", and not a clone is much less exposed. Options, in order of cleanliness: (1) seek a written release from Linda Johnson, through LibriVox or Keith Ito (kito@kito.us is listed on the dataset page); (2) use LJSpeech for analysis and rule derivation only, and ship voices that are pitch, formant and timbre transformed so they don't read as her; (3) record a consenting speaker. Never use her name in the voice name. This is inference, not legal advice.
- Audio quality: LJSpeech's MP3-sourced 22.05 kHz audio is fine for formant and F0 measurement and diphone extraction for a voice that runs at 22.05 kHz. It caps bandwidth at about 11 kHz and may carry MP3 pre-echo on stops, which matters if the toolkit targets 44.1 or 48 kHz macOS voices. Hi-Fi TTS or self-recorded audio is better there.

### Gaps
- The live librivox.org pages timed out. LibriVox quotes are from Wayback Machine 2025 snapshots, so wording may have changed since.
- I found no record of Linda Johnson's consent or objection either way, and no LibriVox policy on synthetic-voice use of recordings downstream.
- I did not check the current text or status of the Tennessee ELVIS Act, the California digital-replica laws (AB 2602 / AB 1836), New York's digital replica law, or the EU AI Act's deepfake labeling duty (Art. 50) as they apply to a shipped TTS voice.
- Common Voice: I could not open the card (gated) to confirm CC0 this session. It is crowd-sourced, so single speakers with many hours are rare, and it is poorly suited to voice building.
- NST (Nordic Language Technology) corpora are Norwegian, Swedish and Danish, not English. I did not verify their license this session.
- Jenny (Dioco) dataset license: not found. Unknown.
- M-AILABS per-speaker hours for English were not individually verified, and the dataset's original download host may be offline.

## Q3. Patents: PSOLA, unit selection, formant techniques

### Takeaway
The core PSOLA patent (EP0363233, France Telecom, 1988 priority) is listed as expired. Klatt-era formant synthesis (1980 publications, DECtalk 1984) is far past any 20-year term. I found no evidence of live patents on the classical techniques, but I did no exhaustive freedom-to-operate search.

### Cited findings
- EP0363233 "Procédé et dispositif de synthèse de la parole par addition-recouvrement de formes d'onde" (the PSOLA patent). Google Patents shows EP0363233B1 as "Expired - Lifetime", with assignees France Telecom / the French government (now Orange SA). Google notes the status is not a legal conclusion — [Google Patents EP0363233](https://patents.google.com/patent/EP0363233)
- Its priority is FR 8811517 (Sept 1988) and the EP application is dated 1 Sept 1989. A 20-year term means lapse around 2009 at the latest (my arithmetic) — [EP0363233A1 PDF](https://patentimages.storage.googleapis.com/17/aa/ef/f58096877d1960/EP0363233A1.pdf)
- Related PSOLA-family patents named in later documents: US 5,479,564 and EP-0706170 (1990s filings) — [search summary of Google Patents results](https://patents.google.com/patent/US5987413)
- TD-PSOLA was published by Charpentier and Moulines at Eurospeech 1989, so the method has been public prior art since 1989 — [charpentier89 Eurospeech](https://www.isca-archive.org/eurospeech_1989/charpentier89_eurospeech.pdf)
- TGSpeechBox's provenance statement: its formant, LF-glottal and SVF-resonator methods "are drawn from published academic literature (Klatt 1980, Klatt & Klatt 1990...)", and "No code in this repository knowingly implements patented algorithms" — [TGSpeechBox readme](https://github.com/tgeczy/TGSpeechBox)

### Inferences
- Any patent filed before about Dec 2006 has expired by Dec 2026 (20-year term from filing, absent unusual US term adjustments). That covers TD-PSOLA (1988), MBROLA/MBR-PSOLA (mid-1990s), classic unit selection (Hunt & Black 1996, AT&T NextGen late 1990s), Klatt/KLSYN88, the LF glottal model (1985) and Fujisaki pitch modeling (1980s).
- The residual patent risk sits in post-2006 refinements (some prosody-modification, voice-conversion or vocoder tricks). A deterministic engine built from pre-2006 literature is at very low patent risk.

### Gaps
- I did not pull the EPO Register legal-status record or check US counterpart expiry dates for US 5,479,564 or other PSOLA-family US patents.
- No targeted search was done for unit-selection patents (AT&T, Lernout & Hauspie/Nuance, IBM).
- Apache-2.0 components (SPTK, misaki) carry an explicit patent grant. MIT, BSD and the custom CMU licenses do not.

## Q4. MIT code meeting GPL data (eSpeak NG dictionaries etc.) and how projects avoid GPL

### Takeaway
The pattern that survives is the one TGSpeechBox and misaki use: keep the MIT engine phonemizer-agnostic (IPA in), make eSpeak NG an optional, separately installed runtime fallback, and never ship eSpeak data or tables in the MIT artifact. Statically linking eSpeak NG makes the combined binary GPL-3.0. Piper's history shows this exact trap.

### Cited findings
- TGSpeechBox: the core is MIT, but "distributed binaries that link against eSpeak-NG are covered by ... GPLv3" (its Android, iOS/macOS AU and SAPI5 builds). The CLI renderer "optionally loads the system's libespeak-ng.so via dlopen at runtime, but the base tool (IPA from stdin) is phonemizer-agnostic and fully MIT" — [TGSpeechBox readme](https://github.com/tgeczy/TGSpeechBox)
- TGSpeechBox also says: "Espeak's formant tables (which this project used from the original Speechplayer) will gradually move away and become their own formant tables". So GPL-origin eSpeak formant data still sits inside the "MIT" project. NV Access's permission cannot cover data whose copyright holder is the eSpeak author(s) — [TGSpeechBox readme](https://github.com/tgeczy/TGSpeechBox)
- misaki (Apache-2.0): English G2P with `fallback=None` by default. You opt into eSpeak by passing `EspeakFallback`, installing `phonemizer-fork` and system espeak-ng separately. A TODO plans "seq2seq fallback models on dictionaries" to remove the need for it — [hexgrad/misaki](https://github.com/hexgrad/misaki)
- The phonemizer package that wraps eSpeak is itself GPL-3.0 — [bootphon/phonemizer](https://github.com/bootphon/phonemizer)
- Piper: the original repo was MIT but used GPL eSpeak NG through a separate piper-phonemize library. The successor piper1-gpl embedded espeak-ng directly and changed to GPLv3 in the same release — [piper1-gpl releases](https://github.com/OHF-Voice/piper1-gpl/releases); [rhasspy/piper](https://github.com/rhasspy/piper)
- A Dec 2026 TGSpeechBox issue opens with the author "thinking about building my own formant synthesis system to avoid eSpeak license issues". This is evidence of live demand for a GPL-free stack — [TGSpeechBox #228](https://github.com/tgeczy/TGSpeechBox/issues/228)

### Inferences
- Reading eSpeak NG's `*_list`/`*_rules` files as data at runtime is not clearly "mere aggregation". The rules are a program-like language interpreted by the engine, and eSpeak's own files are GPL. Translating them into your own format is probably a derivative work. The safest stance is to never bundle, transcode or derive tables from eSpeak NG data. If users want eSpeak's language coverage, let them point the engine at a separately installed eSpeak (dlopen or out-of-process). Even dlopen is contested under FSF interpretation, and out-of-process IPC is cleaner.
- For a clean English front end: CMUdict (BSD-2) plus Flite/Festival LTS rules (BSD-like) plus your own number/abbreviation normalizer gives a fully permissive pipeline.
- Clean-room hygiene matters here. Contributors who have worked inside eSpeak's klatt.c, DECtalk or SAM sources should not author the equivalent MIT modules. Record provenance per file, as TGSpeechBox's readme does.

### Gaps
- I found no court ruling or FSF/SFC statement specific to TTS dictionaries-as-data.
- I did not verify whether Kokoro's own `kokoro` Python package declares espeak as an optional extra or a hard dependency.

## Q5. What would make an MIT synth "the best": user needs and unfilled gaps

### Takeaway
Screen-reader users want formant-style responsiveness, predictability at very high rates and a tiny footprint, the qualities DECtalk and Eloquence are loved for. Both are proprietary, Eloquence is a 32-bit-era DLL now needing helper-process hacks under 64-bit NVDA 2026.1, and the open alternatives are GPL (eSpeak NG, NV Speech Player) or very new (TGSpeechBox). A mature, permissively licensed, 64-bit, cross-platform (NVDA, SAPI5, speech-dispatcher, macOS/iOS AU, Android) formant engine with its own lexicon is the open niche.

### Cited findings
- NV Speech Player's rationale: Klatt synths like DECtalk and Eloquence "are well suited for use by the blind as they are extremely responsive, their pronunciation is smooth and predictable, and they are small in memory footprint". It says the blind "tend to care more about responsiveness and predictability over prettiness". The project is unmaintained since 2021 — [nvSpeechPlayer readme](https://github.com/nvaccess/nvSpeechPlayer)
- NV Access describes eSpeak NG (bundled with NVDA) as very responsive and open source — [NV Access blog](https://www.nvaccess.org/?p=23517)
- NVDA 2026.1 moved to 64-bit and many 32-bit add-ons broke. NVDA added a bridge only for SAPI4 and 32-bit SAPI5, not for general add-ons — [AppleVis thread](https://www.applevis.com/comment/208001); [nvda-users: 32-bit SAPI5 in 2026.1](https://groups.google.com/a/nvaccess.org/g/nvda-users/c/k2aVkpmR44w); [nvda-users: add-ons for 64-bit](https://groups.google.com/a/nvaccess.org/g/nvda-users/c/z_TOySDuatE)
- A community 64-bit Eloquence add-on hosts the original 32-bit DLL in a helper process. Its notes say it does not work on logon or secure screens — [eloquence_64](https://github.qingwei-s.workers.dev/titet11/eloquence_64)
- Eloquence is sold by Code Factory, and ATGuys is a reseller — [AppleVis](https://applevis.com/comment/205014)
- TGSpeechBox targets NVDA and speech-dispatcher, uses LF glottal source, Fujisaki pitch and coarticulation, and is tuned against ETI-Eloquence reference audio. Its own iOS/macOS/Android/SAPI builds are GPL because they link eSpeak — [TGSpeechBox](https://github.com/tgeczy/TGSpeechBox); [release notes](https://newreleases.io/project/github/tgeczy/TGSpeechBox/release/v-310b8)
- Embedded and size angle: SAM's appeal is "less than 39KB" stand-alone, but it is unlicensable — [s-macke/SAM](https://github.com/s-macke/SAM)

### Inferences
- Gaps no MIT engine fills today:
  1. A GPL-free phonemizer and lexicon covering more than English. Every multilingual open front end leans on eSpeak NG.
  2. An App-Store-safe, statically linkable engine for iOS/macOS AU and Android. GPL static linking blocks this, which TGSpeechBox's own GPL mobile builds show.
  3. A tiny, deterministic, MIT engine for game and embedded use: a SAM/DECtalk-style character voice with singing and phoneme control codes, without the IP cloud.
  4. Native 64-bit, secure-screen-safe NVDA support with no helper process.
- What "best" likely means to screen-reader users: very low latency to first sample, intelligibility at 500+ wpm, stable pronunciation (no neural variability), indexing and markers for cursor sync, and a user-editable exceptions dictionary. These are inferred from the NV Speech Player rationale and the Eloquence/DECtalk loyalty. I found no user survey quantifying them.

### Gaps
- No formal survey of NVDA, VoiceOver, game-dev or embedded-dev TTS needs was found. The demand evidence is anecdotal (forum threads, project rationales).
- I did not check whether NV Access would grant the same MIT relicense to other forks, or whether SpeechFX licenses DECtalk commercially today.
