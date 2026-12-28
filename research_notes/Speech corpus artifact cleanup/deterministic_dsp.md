# Deterministic DSP for cleaning artifacts from LJSpeech (unit-selection / PSOLA use)

Scope: non-neural methods for each artifact class, permissive implementations with licenses checked against the actual LICENSE/COPYING files (fetched 2026-12-09 via GitHub raw / gitiles), and the effect of each on epoch-based (GCI / PSOLA) concatenation. Where the evidence was thin I say so.

## Q1. MP3 / perceptual-codec artifacts (birdies, spectral holes, pre-echo, band-limiting)

### Takeaway
The published deterministic approach is blind post-decoder STFT spectral weighting: fill spectral gaps and suppress isolated time-frequency "islands". It has one peer-reviewed paper with a listening test (Desrochers & Lefebvre, AES 2015) and a patent family. No permissive open implementation turned up. For LJSpeech at 22.05 kHz, the "band-limiting near 11 kHz" is the Nyquist limit of the release sample rate, not an MP3 lowpass, so there is nothing to extend inside the file's band.

### Cited Findings
- LJSpeech's own dataset card says the source LibriVox audio was 128 kbps MP3, converted to 16-bit PCM WAV at 22,050 Hz, and that some clips may contain artifacts from the MP3 encoding. — [LJSpeech dataset card (HF)](https://huggingface.co:443/datasets/keithito/lj_speech/blob/main/README.md)
- Desrochers & Lefebvre (AES 139th Convention, 2015) propose a post-processing method that detects and removes the "birdies" artifact by modeling spectral components as partials. It needs only the compressed signal, so it is codec-agnostic, and formal listening tests showed higher perceived quality. Paywalled; I could not read the full text (AES returned 403). — [AES e-lib 17959](https://www.aes.org/e-lib/browse.cfm?elib=17959)
- A patent family on birdies suppression frames it as spectral weighting / short-term spectral attenuation after the decoder, working blind with no original audio or side info. It splits the problem into (a) spectral gap filling and (b) spectral island suppression. Islands are defined as abrupt magnitude bursts in time and frequency surrounded by very low magnitudes. The STFT is used and the output is spectrum × per-bin gain. — [US patent 12175988 (USPTO PDF)](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/12175988); related [US 11170794](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/11170794), [US 12067995 (artificial bandwidth limitation detection)](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/12067995)
- HANCE's "Mind the gaps" article (company blog, 2021, not peer reviewed) says magnitudes in MP3 spectral gaps are typically zero, so a mask/gain cannot recover them. Its gap filler is a learned CNN (U-Net), with a proprietary non-neural phase estimate. No listening test is reported. **Not deterministic and not usable**, but it confirms that holes need synthesis, not attenuation. — [HANCE article](https://660ff0c09df65c0e39b3ca28--silly-darwin-a00150.netlify.app/articles/mind-the-gaps)
- Hydrogenaudio practitioners argue that covering MP3 artifacts needs very destructive post-processing (forum opinion, low evidentiary weight). — [Hydrogenaudio thread](https://hydrogenaudio.org/index.php/topic,1117.0.html)
- The patent family is Fraunhofer-assigned (per the USPTO records above). It is a potential IP encumbrance for a port of that exact method. — [US 12175988](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/12175988)

### Inferences
- **Island suppression** (attenuating isolated short TF peaks) is a magnitude-only gain, so it keeps STFT phase and is easy to port: a 2-D neighborhood test on |X| followed by a gain. Birdies are tonal blips lasting a few frames. A median filter over 3 to 5 frames per bin, applied only where a bin is far above its TF neighborhood and the frame is not voiced-harmonic, is a defensible deterministic variant. That last part is my design suggestion, not from a source.
- **Gap filling** adds energy, so the phase of the added component has to be invented. Random or neighbor-copied phase in voiced frames would add aperiodic energy between harmonics. That would likely *raise* perceived roughness and perturb GCI-based pitch marks. Restrict any filling to unvoiced or high-frequency regions, or skip it.
- At 128 kbps, birdies and holes are much rarer than at the low bitrates that motivate this literature (HANCE used 32 kbit/s). Treat it as a hypothesis that LJSpeech MP3 artifacts cause the "metallic" percept. Concatenation (PSOLA phase incoherence at joins, harmonic smearing from pitch modification) is a competing explanation that has to be ruled out first, for example by resynthesizing an unmodified utterance through the same epoch-cut/OLA pipeline at unchanged pitch and timing.
- Pre-echo: MP3 pre-echo spreads quantization noise across a long block before a transient. In speech it mainly affects plosive bursts. I found no deterministic speech-specific pre-echo remover. A time-domain envelope gate before detected onsets is possible but untested here.
- Bandwidth: LJSpeech is 22.05 kHz, so content stops at about 11.025 kHz by definition. Bandwidth extension would only matter if you upsample, and unit selection does not need that.

### Gaps
- Full text and listening-test numbers of Desrochers & Lefebvre 2015 (paywall).
- No permissive open-source implementation of birdie suppression or spectral-hole filling was found.
- No measurement of the actual MP3 lowpass or hole density in LJSpeech. Measure it directly: long-term average spectrum, and per-frame count of bins more than 60 dB below the frame median.

## Q2. Classical enhancement: Wiener, MMSE-STSA, log-MMSE, decision-directed, minimum statistics, spectral subtraction

### Takeaway
All of these are real-valued per-bin STFT gains applied to the noisy spectrum, so they keep the noisy phase. The known side effect is musical noise, which the decision-directed a-priori-SNR smoothing largely suppresses. On a high-SNR audiobook corpus their benefit is small, and their risk is attenuating low-level speech and codec-coloured bins.

### Cited Findings
- Ephraim–Malah MMSE-STSA (1984) and log-spectral (LSA, 1985) estimators are the basis of SpeexDSP's denoiser. Its `preprocess.c` cites them plus Cohen & Berdugo 2001 (MCRA-style noise estimation) and a psychoacoustic AEC/NR paper. — [speexdsp preprocess.c header](https://raw.githubusercontent.com/xiph/speexdsp/master/libspeexdsp/preprocess.c)
- Cappé (IEEE TSAP 2(2):345–349, 1994) showed that the decision-directed a-priori SNR estimate is the main mechanism by which the Ephraim–Malah suppressor avoids musical noise. Musical noise is residual sinusoidal components at random frequencies that come and go each frame. Earlier fixes only reduced it, or eliminated it by noise overestimation that distorts speech. — [Cappé 1994 self-archive](https://www.di.ens.fr/olivier.cappe/Publications/Self-archive/ephma94.pdf)
- Cohen (Technion) notes that with decision-directed a-priori SNR, MMSE gain functions can still leave residual musical noise, and proposes non-causal estimators. Non-causal is fine for offline corpus processing. — [Cohen, IEEE SPL Nov 2005](https://webee.technion.ac.il/Sites/People/IsraelCohen/Publications/SC_Nov2005.pdf)
- Martin 2001 (IEEE TSAP 9(5):504–512): a noise PSD estimator with no VAD. It tracks spectral minima per band over a window, with optimal time-varying smoothing and bias compensation, and suits real-time use. — [RWTH IKS record](https://www.iks.rwth-aachen.de/publikationen/publications-detail//martin01c/); [dblp](https://dblp.org/rec/journals/taslp/Martin01)
- Hu & Loizou (Speech Communication 49(7–8), 2007) ran a subjective ITU-T P.835 comparison of 13 algorithms on NOIZEUS (signal distortion, noise distortion, overall). Wiener-as and multiband spectral subtraction were the best low-complexity performers. I could not get the logMMSE-vs-Wiener signal-distortion figures. — [PMC copy](https://pmc.ncbi.nlm.nih.gov/articles/PMC2098693)
- pyroomacoustics `SpectralSub` (MIT): gain G = max(((P − βP_N)/P)^α, G_min), with noise P_N as the minimum over the last L frames. Its docstring says it works best at positive SNR and with stationary noise, and that too much reduction (db_reduc) can be detrimental. The same package has `iterative_wiener.py` and `subspace.py`. — [pyroomacoustics spectral_subtraction.py](https://raw.githubusercontent.com/LCAV/pyroomacoustics/master/pyroomacoustics/denoise/spectral_subtraction.py)
- WebRTC NS (BSD-3 plus a separate PATENTS grant): fixed 256-point FFT, 160-sample frames (10 ms at 16 kHz), quantile noise estimator, speech-probability features (LRT, spectral flatness, spectral difference), and a Wiener filter. — [WebRTC ns/ dir](https://webrtc.googlesource.com/src/+/refs/heads/main/modules/audio_processing/ns/); [ns_common.h](https://webrtc.googlesource.com/src/+/refs/heads/main/modules/audio_processing/ns/ns_common.h)
- noisereduce (MIT) uses "spectral gating": a per-frequency threshold from noise statistics, giving a mask, in stationary and non-stationary variants. Its README says the stationary algorithm is "based (but not completely reproducing)" on Audacity's Noise Reduction effect, which is GPL. Newer versions add a PyTorch implementation. — [noisereduce README](https://raw.githubusercontent.com/timsainb/noisereduce/master/README.md); [LICENSE](https://raw.githubusercontent.com/timsainb/noisereduce/master/LICENSE)

### Inferences
- Musical noise and MP3 birdies are perceptually the same kind of artifact (isolated tonal TF blips). A gain rule without temporal smoothing can *create* more of them on top of the codec's. Decision-directed or non-causal a-priori-SNR smoothing plus a gain floor (G_min about −12 to −15 dB, not −30) is the conservative choice. This is a design inference from Cappé and pyroomacoustics' caveat.
- In MP3-decoded audio, bins the encoder quantized to zero will read as "zero noise / zero speech". Any min-statistics estimator will see artificially low minima in holed bands, so it underestimates noise there. This interaction is inferred, not measured in a source.
- WebRTC NS is fixed at 16 kHz bands internally (with split-band handling for higher rates), so it does not run natively at 22.05 kHz. You would need to resample, which breaks sample-exact identity with the original, or reimplement. Treat it as a reference design, not a drop-in.
- For a quiet audiobook corpus the cleanest win is usually a very mild, stationary noise-floor reduction (Martin min-stats for the noise PSD, log-MMSE gain with a high floor), checked by a listening A/B on concatenated output, not on the raw corpus.

### Gaps
- No listening test found measuring classical enhancement applied specifically to MP3-decoded, high-SNR speech.
- No source quantifying how log-MMSE versus Wiener affects later GCI detection.

## Q3. Dereverberation (WPE, single-channel spectral dereverb)

### Takeaway
WPE is a linear (per-frequency, multi-frame complex) prediction filter that subtracts predicted late reverberation. It is described as introducing no nonlinear distortion and works single-channel. It does change complex STFT values (both magnitude and phase) in reverberant bins, but the prediction delay leaves the direct path and early reflections untouched. nara_wpe is MIT. Offline WPE needs the whole utterance, which is fine for a corpus.

### Cited Findings
- nara_wpe LICENSE is MIT (Copyright 2018 Communications Engineering Group, Paderborn University). It provides iterative offline WPE, block-online WPE, and recursive frame-online WPE in NumPy (plus TF/Torch). — [nara_wpe LICENSE](https://raw.githubusercontent.com/fgnt/nara_wpe/master/LICENSE); [README](https://raw.githubusercontent.com/fgnt/nara_wpe/master/README.rst)
- nara_wpe's `ntt_wpe.py` is only a wrapper that calls NTT's original WPE MATLAB package, downloaded separately from NTT (via pymatbridge). Its defaults are taps=10, delay=3, iterations=3, 16 kHz, STFT 512/128. The NTT package is not covered by nara_wpe's MIT license; I did not verify NTT's own license. Port from `wpe.py`, not the NTT code. — [ntt_wpe.py](https://raw.githubusercontent.com/fgnt/nara_wpe/master/nara_wpe/ntt_wpe.py)
- nara_wpe's README cites a JHU CHiME-5 study (Manohar et al., ICASSP 2019) finding nara_wpe at least as good as NTT WPE in all reported conditions. — [README](https://raw.githubusercontent.com/fgnt/nara_wpe/master/README.rst)
- WPE is linear filtering and does not introduce signal distortions, so it can be combined safely with later processing. — [Speaker diarization review, arXiv 2101.09624](https://arxiv.org/pdf/2101.09624)
- Linear dereverberation can use both STFT amplitude and phase, or amplitudes only with phase left unaltered. Reverberation severely corrupts spectral phase because it superposes time-shifted, attenuated copies. — [arXiv 1811.00078](https://arxiv.org/pdf/1811.00078)
- Standard WPE needs the whole utterance before computing filter taps. Its iterative estimation can be suboptimal and expensive. — [GAN dereverb paper, arXiv 1806.09325](https://arxiv.org/pdf/1806.09325); [Convolutive Prediction](https://ar5iv.labs.arxiv.org/html/2108.07376)
- Reverberation "dramatically" degrades GCI precision, while additive noise degrades it slowly (Drugman et al. quantitative GCI review). — [arXiv 2001.00473](https://ar5iv.labs.arxiv.org/html/2001.00473)

### Inferences
- Because reverb hurts GCI precision far more than noise does, mild WPE (single channel, delay 2–3 frames, 10–20 taps at 22.05 kHz) is the enhancement most likely to *help* REAPER epoch consistency, *if* LJSpeech has audible room reverb. The direct-path phase that defines the excitation peak is outside the prediction window, so epoch positions should survive. Verify by running REAPER before and after and comparing GCI positions (median absolute shift, insertions, deletions).
- Single-channel spectral dereverb (late-reverb PSD from an exponential-decay model, then a spectral-subtraction gain) is magnitude-only and keeps phase, but it inherits the musical-noise risk from Q2.
- Length: nara_wpe operates on STFT frames, so exact length depends on the STFT/ISTFT wrapper (see Q6).

### Gaps
- No measurement of LJSpeech's T60 or DRR was found. Estimate it before deciding WPE is worth it.
- NTT WPE package license not verified.

## Q4. Declicking, plosive/pop removal, declipping, low-cut/DC removal

### Takeaway
The classical deterministic tools are AR-model detection and interpolation (Janssen et al. 1986, Godsill & Rayner) for clicks and short gaps, sparsity-based declipping (SPADE, consistent IHT), and zero-phase high-pass for DC and rumble. Most open declipping toolboxes are GPL or tied to GPL LTFAT. SPADE is reported BSD-3. All of these modify only flagged samples or are zero-phase, so they are compatible with epoch preservation.

### Cited Findings
- Janssen-style AR interpolation is described as state of the art for compact gaps up to about 80 ms. Mokrý et al.'s regularized-AR work publishes code, and their Janssen baseline uses parts of SMALLbox. — [arXiv 2410.17790](https://arxiv.org/pdf/2410.17790); [project page](https://ondrejmokry.github.io/RegularizedAutoregression)
- `ondrejmokry/RegularizedAutoregression`: GitHub reports no license, so it is all-rights-reserved by default and **not usable** without permission. — GitHub API metadata (checked 2026-12-09), [repo page](https://ondrejmokry.github.io/RegularizedAutoregression)
- `rajmic/declipping2020_codes` (large-scale declipping benchmark: Janssen, SPADE variants and others) is **GPL-3.0**, and depends on LTFAT, which is also **GPL-3.0**. Do not port. — GitHub API license metadata; [benchmark page](https://rajmic.github.io/declipping2020); overview [arXiv 2005.10228](https://ar5iv.labs.arxiv.org/html/2005.10228)
- Gribonval's group released SPADE (sparse/cosparse declipping) under BSD-3-Clause (per the author's announcement; I did not fetch the license file). — [Gribonval blog](https://perso.ens-lyon.fr/remi.gribonval/?p=647); method [arXiv 1506.01830](https://arxiv.org/pdf/1506.01830)
- Consistent Iterative Hard Thresholding for declipping: Kitić et al., ICASSP 2013. — [arXiv 1303.1023](https://arxiv.org/pdf/1303.1023)

### Inferences
- Janssen AR interpolation (fit AR(p) by least squares on surrounding samples, solve for the missing samples) is well documented in the original 1986 paper and textbooks. Writing it from the paper in Swift (Accelerate LAPACK solves) avoids all license issues. Click *detection* is the AR residual exceeding k·σ.
- Plosive pops are low-frequency bursts. Use a zero-phase (forward-backward or linear-phase FIR with delay compensation) high-pass, or a dynamic low-shelf gated on detected bursts. An IIR minimum-phase high-pass shifts low-frequency phase and can move epoch estimates slightly. A zero-phase filter keeps them aligned to the sample.
- DC removal: subtract per-file mean, or a zero-phase high-pass at about 40–60 Hz, which is below the speaker's f0. LJSpeech's speaker is female, and her f0 sits well above that cutoff.
- Clipping in LJSpeech: unknown. Count samples at or near ±full-scale runs before investing in declipping.

### Gaps
- Licenses of SPADE code and SMALLbox not verified from the actual files.
- No data on prevalence of clicks or clipping in LJSpeech.

## Q5. Deterministic bandwidth extension

### Takeaway
Classical artificial bandwidth extension (ABE) splits into wideband envelope estimation (often LPC) and excitation regeneration (spectral folding/translation or a nonlinearity). Folding is known to give mismatched harmonic structure and metallic high-frequency artifacts. For LJSpeech at 22.05 kHz this is mostly irrelevant, and on the stated "metallic" complaint it is counter-indicated.

### Cited Findings
- Spectral folding mirrors a band into the missing range. It can produce a harmonic structure that does not match the speech, and metallic high-frequency artifacts. — [US 8386243 "Regeneration of wideband speech"](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/8386243) (and family [9947340](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/9947340), [10657984](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/10657984))
- Folding leaves a gap near 4 kHz for 3.4 kHz band-limited input. A nonlinear operator is an alternative. — [US 7216074](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/7216074)
- ABE is commonly split into envelope estimation and excitation regeneration, and LPC envelopes of about 10 coefficients are typical. — [AAU thesis](https://projekter.aau.dk/projekter/files/9924416/Artificial_Bandwidth_Extension_of_Narrowband_Speech.pdf); [UoC report](https://csd.uoc.gr/~sspl/BSc/Artificial_Bandwidth_Expansion_final.pdf)
- Pulakka's Aalto dissertation reports perceived-quality gains of ABE over narrowband telephone speech. A joint evaluation found only 4 of 12 systems significantly improved quality across all tested languages. — [Aalto dissertation](https://aaltodoc.aalto.fi/server/api/core/bitstreams/59d20eb8-0cb8-450b-a92b-8a459d10e83d/content)

### Inferences
- Skip BWE. It adds synthetic high-band content with invented phase, which is exactly the kind of aperiodic or mismatched-harmonic energy that sounds metallic after PSOLA.

### Gaps
- No ABE study on audiobook or TTS-corpus speech was found.

## Q6. Phase, epochs, PSOLA, exact length

### Takeaway
Magnitude-gain methods (spectral subtraction, Wiener, MMSE-STSA/LSA, spectral gating, island suppression, spectral dereverb) keep the noisy STFT phase per bin. WPE changes complex values (phase too) only in the predicted-reverb part. Gap filling and BWE must invent phase. Zero-phase or delay-compensated linear-phase filters preserve epoch positions exactly. STFT/ISTFT can return exactly N samples if you pad and trim (librosa's `istft(length=N)`).

### Cited Findings
- librosa `istft` has a `length` argument: if provided, the output is zero-padded or clipped to exactly `length` samples. librosa is ISC licensed (permissive). — [librosa spectrum.py](https://raw.githubusercontent.com/librosa/librosa/main/librosa/core/spectrum.py); GitHub license metadata ISC
- scipy (BSD-3-Clause) provides `ShortTimeFFT.istft` with explicit index bounds. — [scipy _short_time_fft.py](https://raw.githubusercontent.com/scipy/scipy/main/scipy/signal/_short_time_fft.py)
- In the WPE hearing-aid pipeline, the Wiener post-filter is applied with the phase left unchanged. — [arXiv 2204.02978](https://arxiv.org/pdf/2204.02978)
- GCI detectors: ZFR and SEDREAMS stay nearly unchanged in reliability under additive noise, while reverberation dramatically hurts precision. DYPSA degrades from about 30 dB SNR and severely below 10 dB. — [Drugman et al. review, arXiv 2001.00473](https://ar5iv.labs.arxiv.org/html/2001.00473)
- REAPER (the epoch tracker in use) is Apache-2.0. — GitHub license metadata, [google/REAPER](https://github.com/google/REAPER)

### Inferences
- A real, non-negative gain per bin leaves each bin's phase intact. But because the gain varies across frequency and time, OLA reconstruction is a time-varying filter whose impulse response is not strictly zero-phase. Small group-delay distortions appear where gain changes sharply between adjacent bins or frames. Smoothing gains across frequency (and avoiding deep notches) keeps the effective filter close to zero-phase, which keeps GCIs close to where they were.
- Exact length and alignment: use a COLA window (Hann at 50% or 75% hop), pad by win−hop on both sides before analysis, ISTFT, then trim the same pad. Assert `output.count == input.count` and check that a unity-gain pass gives a null test residual below −100 dB. That proves the framework is transparent before any gain is applied.
- Practical guard: since epochs come from REAPER on the *original* audio, you can keep the original epoch file and apply the cleaned waveform underneath. That only holds if the cleaning is verified not to shift peaks. Measure the max per-epoch peak shift of the LP residual or waveform, before vs after.
- Alternative that avoids all phase concerns: compute gains, then apply them only as a mild join-time spectral smoothing in the synthesizer, rather than rewriting the corpus.

### Gaps
- No published study measuring PSOLA output quality before and after corpus enhancement.

## Q7. Permissive libraries: licenses (verified from files unless noted)

### Takeaway
Usable (MIT/BSD/ISC/Apache): nara_wpe, pyroomacoustics, noisereduce, SpeexDSP, WebRTC APM NS, librosa, scipy, REAPER, RNNoise (but RNNoise is neural). Avoid: Audacity (GPLv2+/v3), SoX (sox app GPL, libsox LGPL), LTFAT and the declipping2020 benchmark (GPL-3.0), and any unlicensed repo.

### Cited Findings
- **noisereduce**: MIT, Copyright 2019 Tim Sainburg. Caveat: the README says the stationary algorithm is based on Audacity's GPL noise reduction. It reads as a reimplementation, not copied code, but a Swift port should be written from the algorithm description, not from Audacity's C++. — [LICENSE](https://raw.githubusercontent.com/timsainb/noisereduce/master/LICENSE); [README](https://raw.githubusercontent.com/timsainb/noisereduce/master/README.md)
- **nara_wpe**: MIT (Paderborn University 2018). The NTT wrapper calls separately downloaded NTT code. — [LICENSE](https://raw.githubusercontent.com/fgnt/nara_wpe/master/LICENSE)
- **pyroomacoustics**: MIT (repo, and file header of `denoise/spectral_subtraction.py`); also has `iterative_wiener.py` and `subspace.py`. — [spectral_subtraction.py](https://raw.githubusercontent.com/LCAV/pyroomacoustics/master/pyroomacoustics/denoise/spectral_subtraction.py)
- **SpeexDSP**: BSD-style 3-clause. COPYING covers Xiph.org, Jean-Marc Valin, Analog Devices, CSIRO, David Rowe, EpicGames, and Jutta Degener / Carsten Bormann. `preprocess.c` carries its own 3-clause BSD header (Epic Games, written by Jean-Marc Valin), implementing Ephraim–Malah denoising. GitHub's SPDX detector shows "NOASSERTION" only because the text is non-standard. — [COPYING](https://raw.githubusercontent.com/xiph/speexdsp/master/COPYING); [preprocess.c](https://raw.githubusercontent.com/xiph/speexdsp/master/libspeexdsp/preprocess.c)
- **WebRTC** (APM NS): BSD 3-clause LICENSE, "Copyright (c) 2011, The WebRTC project authors", plus a separate PATENTS "Additional IP Rights Grant". — [LICENSE](https://webrtc.googlesource.com/src/+/refs/heads/main/LICENSE); [PATENTS](https://webrtc.googlesource.com/src/+/refs/heads/main/PATENTS)
- **librosa**: ISC; **scipy**: BSD-3-Clause; **REAPER**: Apache-2.0; **RNNoise**: BSD-3-Clause (neural, so out of scope); **sgmse**: MIT (neural, out of scope). — GitHub license API, checked 2026-12-09
- **Audacity**: GPLv3 overall, with many files GPLv2-or-later. **Do not port.** — [Audacity LICENSE.txt](https://raw.githubusercontent.com/audacity/audacity/master/LICENSE.txt)
- **SoX**: `sox.c` (the application) is GPL, and libsox is LGPL. Linking GPL externals makes libsox GPL. — [SoX COPYING](https://raw.githubusercontent.com/chirlu/sox/master/COPYING). Notable nuance: `src/noisered.c` has its own header from Ian Turner (1999): "freely redistributable and may be used for any purpose. This copyright notice must be maintained." That per-file notice looks permissive, but it is non-standard and the file sits in an LGPL library. Treat it as a legal gray zone and avoid porting it. — [noisered.c](https://raw.githubusercontent.com/chirlu/sox/master/src/noisered.c)
- **rajmic/declipping2020_codes** GPL-3.0; **LTFAT** GPL-3.0; **ondrejmokry/RegularizedAutoregression** no license. — GitHub license API

### Inferences
- Simplest permissive references to port to Swift/Accelerate (vDSP FFT, vForce): pyroomacoustics SpectralSub (about 100 lines), SpeexDSP preprocess (C, fixed or float, includes MMSE-LSA and noise estimation), and nara_wpe `wpe.py` (NumPy; per-frequency covariance solve, maps to LAPACK). All are interpretable, with a handful of named parameters.
- Compute on an M2 / 16 GB: 24 h at 22.05 kHz is about 1.9 G samples (about 7.6 GB as Float32 if loaded at once). Process per-file (about 13k clips) and stream. STFT-gain methods are far faster than real time. WPE's per-bin covariance solves cost more but are still tractable offline. These are rough estimates, not measured.

### Gaps
- SPADE BSD-3 claim not checked against its license file. NTT WPE license unchecked. WebRTC PATENTS text read only in part.

## Q8. Evidence from TTS corpus preparation

### Takeaway
Evidence is mostly from statistical-parametric TTS. Enhancing noisy data before training helps relative to noisy data, but clean recordings are still preferred, and conventional (statistical) enhancement was beaten by learned feature enhancement. Festvox/Festival guidance focuses on recording cleanly and on accurate pitch marks (EGG where possible), not on post-hoc denoising. I found no unit-selection study showing corpus enhancement improved concatenated output.

### Cited Findings
- Valentini-Botinhao et al. (Interspeech 2016): for HMM TTS, a voice trained on RNN-enhanced features ranked significantly higher than voices trained on noisy speech and on speech enhanced with a conventional system. — [Interspeech 2016 paper](https://www.pure.ed.ac.uk/ws/files/26377240/Interspeech2016_Cassia_1.pdf)
- SSW9 2016 companion: RNN-enhanced voices beat noisy data and statistical-model-based enhancement in quality. — [SSW9 paper](https://www.cstr.inf.ed.ac.uk/downloads/publications/2016/SSW9_Cassia_1.pdf)
- Prior work found that enhancing data before training improves quality, but voices built from clean speech are still preferred. — [Valentini-Botinhao ICASSP 2013](https://www.cstr.inf.ed.ac.uk/downloads/publications/2013/Cassia_ICASSP13.pdf); [CSTR abstracts](https://www.cstr.ed.ac.uk/publications/users/cvbotinh_abstracts.html)
- Festvox/CMU voice-building advice is to prevent noise at recording time: a quiet room, no other computers or air conditioning, and a laptop running on battery. — [CMU ICSLP2000 LDOM](https://www.cs.cmu.edu/~awb/papers/ICSLP2000_ldom/node3.html)
- In Festival clunits, pitch-synchronous MFCCs underpin clustering and join costs. Baseline pitch marks come from audio via EST `pda`. Kominek et al. used EGG-derived pitch marks adjusted against audio as an improvement. — [Kominek et al. Interspeech 2005](https://www.isca-archive.org/interspeech_2005/kominek05_interspeech.pdf)

### Inferences
- The SPSS results ("conventional enhancement" < learned enhancement < clean) suggest that deterministic enhancement of an already clean-ish corpus has a low ceiling and real risk. For unit selection, where raw waveforms are replayed, any enhancement artifact (musical noise, flattened low-level detail) is heard directly with no model averaging to mask it. The safe policy is: measure first, apply the mildest magnitude-only processing that removes a *measured* defect, and judge by A/B on concatenated output.
- Since pitch-mark accuracy drives join quality in Festival, improving epoch consistency (for example via mild WPE if reverb is present, or zero-phase DC/rumble removal) is more likely to reduce "metallic" joins than broadband denoising.

### Gaps
- No unit-selection or diphone-PSOLA study was found that measured the effect of corpus denoising or MP3-artifact repair on listener ratings.
- No published characterization of LJSpeech noise floor, reverb, or clipping was found. The project needs its own measurements.
