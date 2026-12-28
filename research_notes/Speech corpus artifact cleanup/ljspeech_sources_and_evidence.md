# LJSpeech sources, restored versions, and evidence on corpus cleaning for TTS

Researched 2026-12-09. Archive.org facts below come from live queries to the archive.org metadata API (`https://archive.org/metadata/<identifier>`) run during this session, not from search snippets.

## 1. Do higher-quality versions of the LJSpeech source recordings exist?

### Takeaway
No. The 128 kbps MP3 is the master. On every one of the seven LibriVox items behind LJSpeech, archive.org marks the 128 kbps CBR MP3 as the `source: original` file; the 64 kbps MP3, VBR MP3, Ogg and M4B files are all derived from it. There is no FLAC or WAV anywhere. LibriVox only accepts 128 kbps CBR 44.1 kHz mono MP3 from readers, so any lossless original would still be on Linda Johnson's own disk. The one real upgrade available is sample rate: the archive.org MP3s are 44.1 kHz, while LJSpeech is 22.05 kHz.

### Cited findings
- Per the LJSpeech page, the audio was recorded in 2016-17 by LibriVox and read by Linda Johnson. The originals were 128 kbps MP3 and the dataset warns they "may contain artifacts introduced by the MP3 encoding." The release is 16-bit PCM mono at 22,050 Hz, segmented automatically at silences, and in the public domain. — [keithito.com LJ Speech page](https://keithito.com/LJ-Speech-Dataset/)
- The seven source books: Morris et al., *Arts and Crafts Essays* (1893); Griffiths, *Chronicles of Newgate Vol. 2* (1884); *Fireside Chats of FDR* (1933-42); *Marion Harland's Cookery for Beginners* (1893); Rolt-Wheeler, *Science-History of the Universe Vol. 5: Biology* (1910); Banks, *Seven Wonders of the Ancient World* (1916); *Report of the President's Commission on the Assassination of President Kennedy* (1964). — [keithito.com](https://keithito.com/LJ-Speech-Dataset/)
- The matching archive.org items, each with licenseurl = Public Domain Mark 1.0:
  - [firesidechats_1705_librivox](https://archive.org/details/firesidechats_1705_librivox) (31 tracks)
  - [chroniclesofnewgate_2_1611_librivox](https://archive.org/details/chroniclesofnewgate_2_1611_librivox) (22 tracks; description reads "Read in English by Lynne T; Linda Johnson")
  - [warrenreport_1612_librivox](https://archive.org/details/warrenreport_1612_librivox) (50 tracks; "volunteer readers")
  - [seven_wonders_ancient_world_1704_librivox](https://archive.org/details/seven_wonders_ancient_world_1704_librivox) (8 tracks)
  - [artscraftsessays_1709_librivox](https://archive.org/details/artscraftsessays_1709_librivox) (36 tracks)
  - [marion_harlands_cookery_1705_librivox](https://archive.org/details/marion_harlands_cookery_1705_librivox) (14 tracks; "Read in English by Linda Johnson; BettyB; David J. Hastings; MargaretD; LizMorey; Suzie")
  - [science_history_of_the_universe_vol_5_1703_librivox](https://archive.org/details/science_history_of_the_universe_vol_5_1703_librivox) (27 tracks)

  Several of these are group recordings, so only Linda Johnson's sections went into LJSpeech. A second *Arts and Crafts Essays* item from 2023 exists (arts_and_crafts_2309_librivox), but it postdates LJSpeech and is not the source.
- The format inventory is the same on all seven items: "128Kbps MP3" (flagged `source: original`), plus "64Kbps MP3", "VBR MP3", "Ogg Vorbis", spectrogram PNGs and M4B audiobooks. No FLAC, WAV or other lossless format. — archive.org metadata API, e.g. [warrenreport_1612_librivox metadata](https://archive.org/metadata/warrenreport_1612_librivox)
- LibriVox requires 128 kbps CBR, 44.1 kHz, mono MP3 at 86-92 dB. A forum admin says the 64 kbps files are derived at 22,050 Hz from the 128 kbps uploads, and that FLAC or 48 kHz submissions are not accepted. This is from forum posts, not the official wiki. — [LibriVox forum "File formats?"](https://forum.librivox.org/viewtopic.php?p=1474464); [Univ. of Oregon guide to publishing with LibriVox](https://blogs.uoregon.edu/audiobookguide/proof-listening)
- NVIDIA's Hi-Fi TTS paper documents the same layout: the LibriVox ZIP bundles are 22.05 kHz MP3, while the per-chapter links point to 128 kbps MP3 at 44.1 kHz, which is what they downloaded. — [Hi-Fi TTS, Bakhturina et al., arXiv 2104.01497](https://arxiv.org/abs/2104.01497v2)

### Inferences
- LJSpeech was probably built from either the 64 kbps / 22.05 kHz derivatives or a resample of the 128 kbps files. If it came from the 64 kbps derivatives, it went through two lossy encodes, and re-cutting from the 128 kbps masters would remove one. I could not confirm which file Keith Ito used (see Gaps). Checking this is cheap. Download one 128 kbps chapter, resample to 22.05 kHz, align it with the matching LJ clips, and difference them, or compare spectra above about 8 kHz.
- For mono speech, 128 kbps MP3 is generous: roughly 256 kbps stereo-equivalent. At 44.1 kHz, LAME's lowpass sits far above LJSpeech's 11.025 kHz Nyquist. Going back to the 44.1 kHz masters would add 11-16 kHz bandwidth, which helps fricatives and "air" but would not touch artifacts in the 0-11 kHz band. (This is engineering reasoning, not a published measurement.)
- Public domain status: LJSpeech is public domain per its author. The archive.org items carry the PD Mark, and LibriVox recordings are public domain by policy, so re-deriving audio from the masters causes no licence problem for an MIT project.

### Gaps
- Not confirmed whether LJSpeech was cut from the 64 kbps or the 128 kbps files. The LJSpeech page says only "128 kbps MP3."
- No public evidence that Linda Johnson's lossless originals exist. Asking her through the LibriVox forum is the only route.
- I did not enumerate which chapters of the group recordings she read. The LibriVox catalogue pages list readers per section.

## 2. Are there public restored or enhanced versions of LJSpeech?

### Takeaway
I found one: alibabasglab/LJSpeech-1.1-48kHz, a generative super-resolution upsample to 48 kHz. Its licence text contradicts itself, and the extra high band is invented by a neural network rather than recovered. I found no "LJSpeech-R" or any Miipher, Resemble Enhance, VoiceFixer or DeepFilterNet release of LJSpeech. For a deterministic, MIT-licensed voice, the 48 kHz set is a poor fit.

### Cited findings
- alibabasglab/LJSpeech-1.1-48kHz: 22.05 kHz LJSpeech upscaled to 48 kHz with ClearerVoice-Studio's MossFormer2-based speech super-resolution model, following the HiFi-SR method. It ships as 16-bit mono WAV, keeps the LJSpeech structure, and is 5.73 GB. — [HF dataset card](https://huggingface.co/datasets/alibabasglab/LJSpeech-1.1-48kHz)
- The licence is inconsistent. The HF metadata tag says Apache-2.0, while the card text says "same open license as the original" and then restricts use to "academic and non-commercial purposes" with attribution. Those terms do not match LJSpeech's actual public-domain status. — [HF dataset card](https://huggingface.co/datasets/alibabasglab/LJSpeech-1.1-48kHz)
- JacobLinCool/jl-speech is a male-voice conversion of LJSpeech at 48 kHz (CC-BY-4.0). It is not a restoration of Linda Johnson's voice. — [HF README](https://huggingface.co/datasets/JacobLinCool/jl-speech/raw/main/README.md)

### Inferences
- Super-resolution adds synthetic energy above 11 kHz and leaves the MP3-coded band below it as it was. It cannot remove artifacts that are already in the band.
- Neural enhancement would put a neural network into the data path, which matters given the project's "deterministic only" rule. That rule may be about runtime only, but the person running the project should decide.

### Gaps
- My Hub searches were web-search based. I did not exhaustively list every HF repo with "ljspeech" in its name, and small personal uploads could exist.

## 3. Analogues: LibriTTS-R, Hi-Fi TTS, and cases where enhancement hurt

### Takeaway
For neural TTS, restoring the corpus helped a lot. In LibriTTS-R, TTS MOS rose from roughly 2.5-3.4 to 3.7-4.3. On ground-truth audio, though, the naturalness gain was not significant (4.36 to 4.41), restoration slightly lowered speaker similarity, and a small fraction of files were broken by the restoration itself. The authors warn that artifact-laden restored samples would hurt TTS training.

### Cited findings
- LibriTTS-R is LibriTTS (585 h, 2,456 speakers) restored with Miipher at 24 kHz. Miipher uses w2v-BERT features from 16 kHz input, PnG-BERT text conditioning, a speaker embedding, a DF-Conformer feature cleaner and a WaveFit-5 vocoder. It was trained on 2,680 h of proprietary noisy/clean pairs augmented with noise, reverb and codec degradation. It is distributed on OpenSLR 141. — [Koizumi et al. 2023, arXiv 2305.18802](https://ar5iv.labs.arxiv.org/html/2305.18802)
- Ground-truth MOS, LibriTTS vs LibriTTS-R: test-clean 4.36 vs 4.41, test-other 3.94 vs 4.09. Neither naturalness difference was significant. Side-by-side quality preference for -R was significant (+0.80 and +1.42). — [arXiv 2305.18802](https://ar5iv.labs.arxiv.org/html/2305.18802)
- TTS MOS, by speaker, for models trained on LibriTTS vs LibriTTS-R (train-960): 2.59 vs 4.06; 2.75 vs 4.31; 3.35 vs 4.20; 2.74 vs 4.11; 2.83 vs 4.23; 2.97 vs 4.08. One neural TTS architecture was used. — [arXiv 2305.18802](https://ar5iv.labs.arxiv.org/html/2305.18802)
- Restoration failures: 2 of 640 manually checked samples were distorted, and the full set was not checked. Speaker similarity fell from 0.784 to 0.762 (test-clean) and from 0.755 to 0.745 (test-other). — [arXiv 2305.18802](https://ar5iv.labs.arxiv.org/html/2305.18802)
- Miipher-2, on LibriTTS test-other: original 2.81, Miipher-1 3.26, Miipher-2 3.46 MOS. — [arXiv 2505.04457](https://arxiv.org/pdf/2505.04457)
- Hi-Fi TTS (CC BY 4.0, about 292 h, 10 speakers) was built from 44.1 kHz 128 kbps LibriVox MP3s. Readers were chosen by listening, and transcripts were kept only at 0% ASR WER. No enhancement was applied; quality came from selection. — [arXiv 2104.01497](https://arxiv.org/abs/2104.01497v2)
- The TITW "in the wild" TTS work applied enhancement plus data selection and reports it is "extremely challenging" to get good TTS from clean but non-studio speech. — [arXiv 2409.08711](https://arxiv.org/html/2409.08711v1)

### Inferences
- The LibriTTS-R gains belong to neural TTS, where the model averages over the data. Unit selection plays the recorded waveform back directly, so any spectral smearing, phase change or vocoder signature from an enhancer goes straight into the output, and it changes the pitch-epoch structure that PSOLA-style joins depend on. A vocoder-resynthesised corpus such as Miipher output (WaveFit) is effectively a different voice, rendered by a neural vocoder.

### Gaps
- I found no controlled study showing that enhancing training data lowered TTS naturalness. The evidence is the LibriTTS-R authors' warning and the drop in speaker similarity.
- VCTK cleaning studies were not covered in the time available.

## 4. Unit selection specifically: audiobook data, recording quality, what was done to the audio

### Takeaway
The Blizzard audiobook tasks show that for unit selection, the dominant problems were segmentation and labelling errors and variability within the data (style, channel, prosody), not codec artifacts. Teams dealt with them by filtering and selecting data, not by enhancing it. I found no Blizzard entry that reported denoising or de-MP3-ing the audio.

### Cited findings
- Blizzard 2013 English: one female speaker (Catherine Byers, Lessac). Participants received about 300 h of chapter-length MP3 and about 19 h of uncompressed WAV, unsegmented. Task EH1 allowed any mix of the MP3 and WAV data. — [Blizzard 2013 rules](https://synsig.it.helsinki.fi/index.php/Blizzard_Challenge_2013_Rules); [Lessac data page](https://www.cstr.ed.ac.uk/projects/blizzard/2013/lessac_blizzard2013/) (non-commercial licence)
- The DFKI/MARY hybrid entry added a statistical model cost (sCost) to target and join costs, to reject bad unit candidates. The related work names transcription and automatic labelling errors as the most frequent problems in unit selection. — [DFKI publication 6988](https://www-live.dfki.de/en/web/research/projects-and-publications/publication/6988); [hybrid MARY TTS pdf](https://www.dfki.de/fileadmin/user_upload/import/6987_hybrid_marytts.pdf)
- CSTR's later Blizzard entry reported that "extreme variation" in parts of the audiobook data caused poor unit selection, and filtered the data with active learning. — [CSTR Blizzard 2016 entry](https://www.cstr.inf.ed.ac.uk/downloads/publications/2016/Cstr2016BlizzardEntry.pdf)
- Blizzard 2012 Phase One data came from Toshiba Research Europe (four audiobooks). — [Blizzard 2012 phase one page](https://www.cstr.inf.ed.ac.uk/projects/blizzard/2012/phase_one/)

### Inferences
- The lesson that transfers to LJSpeech: prune bad units (alignment errors, creaky or breathy outliers, clipped segment ends from the automatic silence-based cuts) and tune join costs before treating MP3 as the main culprit.

### Gaps
- I could not confirm the Blizzard 2012 book list, reader or codec. I recall it as LibriVox Mark Twain read by John Greenman, but that is unverified.
- I did not find Blizzard papers that compared MP3 against WAV portions of the 2013 data in unit selection. Such an A/B would be the ideal evidence and may sit in the ISCA Blizzard 2013 archive ([index](https://www.isca-archive.org/blizzard_2013/index.html)).
- CereVoice and AT&T Natural Voices practice was not found in the sources reached. Those voices were studio-recorded, so they say little about codec effects.

## 5. Do 128 kbps MP3 artifacts matter, and what usually causes "metallic" concatenative output?

### Takeaway
The literature puts "metallic" or "buzzy" sound in PSOLA-family synthesis down to pitch-period repetition or deletion, which creates artificial periodicity, to phase incoherence or imposed phase constraints, and to pitch-mark errors and too much prosody modification. Codec artifacts are not the usual explanation. 128 kbps MP3 is rated "very good" in codec listening tests, and mono speech at that rate is well above the transparency range. MP3 is a weak suspect for "metallic"; the synthesis method is a strong one.

### Cited findings
- Changing duration by repeating or deleting pitch periods introduces unintended periodicity and "produces a metallic quality." Repeating segments in unvoiced regions also gives metallic artifacts. — [USPTO 7912708](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/7912708); [USPTO 7822599](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/7822599)
- In MBROLA / harmonic-PSOLA work, forcing a fixed phase relation across harmonics gives a metallic sound. Randomising phase lessens it but leaves buzziness. — [Aholab Eurospeech 99](https://aholab.ehu.es/ahoweb/files/publicaciones/EUROSPEECH99.pdf); [Aholab ICSP 99](https://aholab.ehu.es/ahoweb/files/publicaciones/icsp99.pdf)
- Perceived PSOLA distortion depends on the phoneme (voiced fricatives are worst), the size of the pitch shift, and the original recording. — [Longster PhD thesis 2003](https://eprints.bournemouth.ac.uk/415/1/Longster%2CJennifer_Ph.D._2003.pdf)
- With a limited unit inventory, selected units cannot avoid modification and concatenation distortion. — [USPTO 6980955](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/6980955)
- Codec listening tests rated 128 kbps LAME MP3 as "very good" and preferred it over every 64 kbps codec tested. — [Wikipedia: Codec listening test](https://www.wikipedia.com/wiki/Codec_listening_test)
- MP3 pre- and post-echo comes from MDCT block windowing and shows mainly at transients (plosive onsets). — [EUSIPCO 2006 paper](https://new.eurasip.org/Proceedings/Eusipco/Eusipco2006/papers/1568979126.pdf)

### Inferences
- Likely causes, in order, for a metallic sound in this pipeline:
  1. Pitch-epoch errors (misplaced or missing GCIs give jitter and phase jumps at joins).
  2. Overlap-add of pitch periods whose phase or spectral envelope don't match at joins.
  3. Pitch or duration modification by period repetition, including in unvoiced regions.
  4. MP3 artifacts.
- A discriminating experiment: synthesize with all prosody modification disabled (pure concatenation at natural F0 and duration), then with modification on. If the metallic quality mostly disappears without modification, PSOLA is the cause. Separately, copy-resynthesize a single natural LJ utterance through the same epoch/OLA pipeline with no unit switching. If that sounds metallic, epoch marking or the OLA windowing is to blame, not unit choice and not MP3. Rebuilding a small voice from the 44.1 kHz 128 kbps masters gives a direct A/B on the codec and resampling path.

### Gaps
- I found no controlled listening test of 128 kbps MP3 on speech specifically (MUSHRA/ABX). Forum claims that speech shows codec artifacts in sibilants are anecdotal and are not cited as findings here.
- I found no paper that measures how MP3 affects GCI/epoch detection accuracy, which is the mechanism that would matter most here.
