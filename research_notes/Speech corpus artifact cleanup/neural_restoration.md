# Neural and hybrid speech enhancement/restoration for an offline LJSpeech cleanup pass

Research date: 2026-12-09. License and repo metadata were pulled live from the GitHub API (`gh api repos/...`) and the Hugging Face model API on that date. Facts marked "(recalled, not re-fetched)" come from my memory of the primary paper and were not re-checked this session. Treat them as leads, not citations.

Framing for the report writer: LJSpeech is already high-SNR studio-ish audiobook speech. Its main defects are 128 kbps MP3 coding artifacts, a 22.05 kHz band limit, and some room/LibriVox mic coloration, not broadband noise. Most of the candidates below are noise suppressors. On clean input they either do almost nothing or over-process. The second big split is mask/filter models, which keep the input phase (so pitch epochs survive), versus vocoder resynthesis, which rebuilds the waveform (so REAPER epochs must be recomputed and timbre may drift).

## Q1. Which candidates are license-compatible with an MIT project, and how do they compare overall?

### Takeaway
Only a handful clear both bars: permissive code and weights licenses, plus inspectable mask/filter output. Those are RNNoise (BSD-3), DeepFilterNet 1/2/3 (MIT or Apache-2.0, weights included), MetricGAN+ (Apache-2.0, 16 kHz only), GTCRN (MIT) and ClearerVoice's MossFormer2/FRCRN (Apache-2.0). Meta Denoiser (CC-BY-NC 4.0), the Miipher reproduction weights (CC-BY-NC-2.0), Apollo (CC-BY-SA 4.0) and AudioSR's 48 kHz "wellsolve" checkpoint (CC-BY-NC 4.0) are ruled out. Sidon v0.1 and Resemble Enhance are MIT, but they are generative resynthesis models.

### Cited Findings

Comparison table (licenses verified 2026-12-09; "Output" means what the network actually applies to the signal):

| Model | Code license | Weights license | Output type | Phase / epochs kept? | Native SR | Verdict for this project |
|---|---|---|---|---|---|---|
| RNNoise (Xiph) | BSD-3-Clause ([GitHub API](https://github.com/xiph/rnnoise)) | Same repo; model files are downloaded from Xiph servers by `autogen.sh`. Training now uses only public datasets ([README](https://github.com/xiph/rnnoise)) | Per-band real gains plus pitch comb filter (hybrid DSP/NN) ([Valin 2018, arXiv:1709.08243](https://arxiv.org/pdf/1709.08243.pdf)) | Real gains keep noisy phase. Pitch filter is mild | 48 kHz only ([README](https://github.com/xiph/rnnoise)) | License OK, most interpretable, smallest. Built for noise, not codec artifacts |
| DeepFilterNet 1/2/3 | MIT or Apache-2.0, dual ([README](https://github.com/Rikorose/DeepFilterNet)) | Same: "All code and model weights in this repository are dual-licensed" ([README](https://github.com/Rikorose/DeepFilterNet)) | 32 ERB real gains plus 5-tap complex deep filter below 4.8 kHz ([DFN demo paper, arXiv:2305.08227](https://arxiv.org/pdf/2305.08227)) | ERB stage keeps phase. DF stage changes low-band phase, but is disabled when local SNR > 20 dB | 48 kHz only ([README](https://github.com/Rikorose/DeepFilterNet)) | Best licensed, inspectable candidate |
| Meta/Facebook Denoiser (Demucs) | CC-BY-NC 4.0; repo archived ([LICENSE](https://github.com/facebookresearch/denoiser)) | CC-BY-NC 4.0 | Waveform-to-waveform U-Net | No mask; waveform regenerated | 16 kHz (recalled, not re-fetched) | Rejected: non-commercial |
| Resemble Enhance | MIT ([GitHub API](https://github.com/resemble-ai/resemble-enhance)) | MIT ([HF card](https://huggingface.co/ResembleAI/resemble-enhance)) | Denoiser plus enhancer: autoencoder, vocoder and latent conditional flow matching (CFM) ([README](https://github.com/resemble-ai/resemble-enhance)) | Enhancer resynthesizes, so no | 44.1 kHz training data ([README](https://github.com/resemble-ai/resemble-enhance)) | License OK. Generative, so it fails the interpretability preference |
| VoiceFixer | MIT ([GitHub API](https://github.com/haoheliu/voicefixer)) | Checkpoints from Zenodo/Baidu. No separate weights license found ([README](https://github.com/haoheliu/voicefixer)) | Analysis module (mel restoration) plus 44.1 kHz neural vocoder ([README](https://github.com/haoheliu/voicefixer)) | No: vocoder resynthesis | 44.1 kHz out ([README](https://github.com/haoheliu/voicefixer)) | Weights license unclear. Generative |
| NVIDIA CleanUNet | MIT ([GitHub API](https://github.com/NVIDIA/CleanUNet)) | Checkpoints in repo (`exp/*/checkpoint/pretrained.pkl`, ~177 MB). Covered by repo MIT by default ([README](https://github.com/NVIDIA/CleanUNet)) | Waveform U-Net with self-attention | Waveform regenerated, so epochs not guaranteed | 16 kHz DNS (recalled, not re-fetched) | License OK. Not interpretable. "Not trained to remove reverb" ([README](https://github.com/NVIDIA/CleanUNet)) |
| CleanUNet 2 | No public code found ([PwC listing "no code implementations"](https://astro.paperswithcode.com/author/ambrish-dantrey); [paper](https://arxiv.org/abs/2309.05975)) | None | Hybrid spectrogram denoiser feeding CleanUNet ([search summary of arXiv:2309.05975](https://arxiv.org/pdf/2309.05975)) | No | n/a | Unavailable |
| Microsoft DNS Challenge repo (NSNet2 baseline, DNSMOS) | Code MIT (LICENSE-CODE). Docs CC-BY-4.0 ([README](https://github.com/microsoft/DNS-Challenge)) | Datasets carry original terms; clean speech is LibriVox public domain ([README](https://github.com/microsoft/DNS-Challenge)) | NSNet2 is a magnitude-gain suppressor (recalled, not re-fetched) | Real gain, keeps phase (recalled) | 16 kHz (recalled) | Mostly useful for DNSMOS as an evaluation oracle |
| SEGAN (segan_pytorch) | MIT ([GitHub API](https://github.com/santi-pdp/segan_pytorch)) | No official pretrained weights confirmed | Waveform GAN | No | 16 kHz | Obsolete. Not recommended |
| MetricGAN+ (SpeechBrain) | Apache-2.0 ([GitHub API](https://github.com/speechbrain/speechbrain)) | Apache-2.0 ([HF card](https://huggingface.co/speechbrain/metricgan-plus-voicebank)) | Magnitude mask with noisy phase (recalled, not re-fetched) | Yes | 16 kHz, VoiceBank | License OK, but 16 kHz would throw away LJSpeech's 8 to 11 kHz band |
| PercepNet (community reimplementation) | BSD-3-Clause ([jzi040941/PercepNet](https://github.com/jzi040941/PercepNet)); no official Amazon/Xiph code | No official weights | 34 band gains plus pitch filter plus envelope postfilter (recalled, not re-fetched) | Yes | 48 kHz | Design is ideal; no maintained weights |
| HiFi-GAN-2 (Su/Jin/Finkelstein) | No official code found | None | GAN vocoder resynthesis | No | 44.1 kHz (recalled) | Unavailable |
| Miipher (Google) | No official release. The project page says nothing about code or weights ([project page](https://google.github.io/df-conformer/miipher/)) | n/a | w2v-BERT features plus text conditioning, then vocoder ([project page](https://google.github.io/df-conformer/miipher/)) | No | 24 kHz (recalled) | Unavailable |
| Miipher reproduction (Wataru-Nakata) | MIT ([README](https://github.com/Wataru-Nakata/miipher)) | **CC-BY-NC-2.0** ([README](https://github.com/Wataru-Nakata/miipher)) | Conformer feature cleaner plus HiFi-GAN ([README](https://github.com/Wataru-Nakata/miipher)) | No | | Rejected: non-commercial weights |
| Sidon v0.1 (sarulab) | MIT ([README](https://github.com/sarulab-speech/Sidon)) | MIT model card ([HF](https://huggingface.co/sarulab-speech/sidon-v0.1)); base w2v-BERT 2.0 is MIT ([HF](https://huggingface.co/facebook/w2v-bert-2.0)); trained on FLEURS-R and LibriTTS-R ([HF](https://huggingface.co/sarulab-speech/sidon-v0.1)) | w2v-BERT 2.0 feature predictor plus vocoder ([README](https://github.com/sarulab-speech/Sidon)) | No | Not stated | Best license among open Miipher-class restorers. Fully generative |
| ClearerVoice-Studio (MossFormer2_SE_48K, FRCRN_SE_16K, HiFi-SR) | Apache-2.0 ([GitHub API](https://github.com/modelscope/ClearerVoice-Studio)) | Apache-2.0 ([MossFormer2_SE_48K](https://huggingface.co/alibabasglab/MossFormer2_SE_48K), [FRCRN_SE_16K](https://huggingface.co/alibabasglab/FRCRN_SE_16K)) | MossFormer2 SE: mask (recalled). HiFi-SR: GAN super-resolution | Mask: mostly. SR: no | 48 kHz / 16 kHz | License OK. Already used on LJSpeech (see Q5) |
| GTCRN | MIT ([GitHub API](https://github.com/Xiaobin-Rong/gtcrn)) | In repo, MIT by default | Ultra-light complex-mask model (recalled, not re-fetched) | Complex mask alters phase slightly | 16 kHz (recalled) | Tiny and portable, but 16 kHz |
| AudioSR (bandwidth extension) | MIT ([GitHub API](https://github.com/haoheliu/versatile_audio_super_resolution)) | `audiosr_basic` is Apache-2.0 ([HF](https://huggingface.co/haoheliu/audiosr_basic)). `wellsolve_audio_super_resolution_48k` is **CC-BY-NC-4.0** ([HF](https://huggingface.co/haoheliu/wellsolve_audio_super_resolution_48k)) | Latent diffusion resynthesis | No | 48 kHz out | Pick the checkpoint with care. Generative |
| NU-Wave 2 | BSD-3-Clause ([GitHub API](https://github.com/maum-ai/nuwave2)) | No official checkpoint license found | Diffusion BWE | No | 48 kHz out | Generative; weights status unclear |
| AERO | MIT ([GitHub API](https://github.com/slp-rl/aero)) | Not verified | Spectral-domain GAN BWE | No | Various | Generative |
| Apollo (lossy-codec repair) | **CC-BY-SA 4.0** ([README](https://github.com/JusperLee/Apollo)) | **CC-BY-SA 4.0**, trained on MUSDB18 ([HF](https://huggingface.co/JusperLee/Apollo)) | Band-sequence generative restoration of MP3 damage ([arXiv:2409.08514](https://arxiv.org/html/2409.08514v2)) | No | 44.1 kHz | Rejected: share-alike, music-trained |
| Apple Voice Isolation (AUSoundIsolation) | Proprietary OS component, subtype 'vois', macOS 13+/iOS 16+ ([Apple forums](https://developer.apple.com/forums/thread/829792), [Xamarin header diff](https://github-redirect.dependabot.com/xamarin/xamarin-macios/wiki/AudioToolbox-iOS-xcode14.0-beta1)) | Weights ship inside macOS, not redistributable | Neural network. Only exposed parameter found was wet/dry mix ([QuietNow, unofficial](https://github.imc.re/spotlightishere/QuietNow/issues/1)) | Unknown | Not documented | Black box. Not reproducible across OS versions |
| WPE dereverb (nara_wpe), DSP reference | MIT ([GitHub API](https://github.com/fgnt/nara_wpe)) | No weights (classical) | Linear-prediction dereverb filter | Linear filter | Any | Deterministic alternative for dereverb |

- The DNS Challenge clean speech is LibriVox, the same source family as LJSpeech ([DNS README](https://github.com/microsoft/DNS-Challenge)).
- RNNoise's latest tag is v0.2, and the repo was last pushed 2025-02-22. DeepFilterNet's latest GitHub release is v0.5.6 (2023-08-31), but the repo was pushed as recently as 2026-11-06. The Meta denoiser repo is archived. (GitHub API, 2026-12-09.)
- Sidon's README scopes its licenses: Sidon v0.1 is MIT, while DialogueSidon/DialogueSidon2 are CC BY-NC 4.0, and the optional `flow-matching` dependency is CC BY-NC 4.0 ([Sidon README](https://github.com/sarulab-speech/Sidon)).

### Inferences
- License-clean plus interpretable plus full-band reduces to DeepFilterNet (48 kHz, ERB gains plus DF) and RNNoise (48 kHz, band gains plus pitch filter). MossFormer2_SE_48K is the license-clean neural alternative if quality matters more than interpretability.
- For generative restoration, Sidon v0.1 (MIT weights) is the only open Miipher-class option whose weights are not non-commercial. The training data licenses matter too. LibriTTS-R is CC BY 4.0 ([OpenSLR 141](https://www.openslr.org/141/)), and FLEURS-R is presumably CC BY 4.0 like FLEURS, though I did not verify that. Neither restricts output use, but the model card states no output-use terms.

### Gaps
- No standalone weights LICENSE for VoiceFixer (Zenodo record not checked), CleanUNet (assumed covered by repo MIT), GTCRN, NU-Wave 2 or AERO checkpoints.
- Apple's license terms for using AUSoundIsolation output in a redistributed dataset were not found. Apple developer documentation for AUSoundIsolation sample rates was not found either ([search](https://developer.apple.com/forums/thread/829792) returned none).
- RNNoise model-file license: the models are downloaded from media.xiph.org, and the repo is BSD-3. I did not confirm a separate notice on the model tarball.

## Q2. What does each model output, and are timing, phase and pitch epochs preserved?

### Takeaway
Real-valued gain masks on an STFT (RNNoise, the DeepFilterNet ERB stage, MetricGAN+, NSNet2) keep the input phase, so glottal-closure instants stay where REAPER found them, give or take analysis/synthesis delay. Complex filters (the DeepFilterNet DF stage, complex-mask models) modify phase in a constrained way. Vocoder-based restorers (Miipher, Sidon, Resemble Enhance, VoiceFixer, AudioSR, NU-Wave, HiFi-GAN-2) regenerate the waveform: epochs move, and polarity and phase are not preserved.

### Cited Findings
- DeepFilterNet works at 48 kHz on 20 ms windows with a 10 ms hop and 2 frames of lookahead (40 ms total latency). Stage 1 predicts 32 ERB-scaled gains, pointwise multiplied with the noisy spectrum. Stage 2 predicts a 5-tap complex filter applied only to the lowest 96 bins (up to ~4.8 kHz). The rest of the spectrum uses the ERB-gain output ([arXiv:2305.08227](https://arxiv.org/pdf/2305.08227)).
- DeepFilterNet predicts a frame-level local SNR ξ in [-15, 35] dB. Below -10 dB both decoders are disabled and a silent spectrum is returned. Above 20 dB the DF decoder is disabled and only the ERB gains apply ([arXiv:2305.08227](https://arxiv.org/pdf/2305.08227)).
- The `deep-filter` CLI and `enhance.py` offer a `--compensate-delay` option that pads to remove the STFT/ISTFT and lookahead delay. There is also an optional `--pf` post-filter that "slightly over-attenuates very noisy sections" ([README](https://github.com/Rikorose/DeepFilterNet)).
- RNNoise is a hybrid DSP/deep-learning design ([Valin, arXiv:1709.08243](https://arxiv.org/pdf/1709.08243.pdf)). (Recalled, not re-fetched: it predicts 22 band gains plus a pitch-period comb filter, and keeps the noisy phase.)
- Resemble Enhance's enhancer is an autoencoder plus vocoder with a latent CFM model trained in stage 2 ([README](https://github.com/resemble-ai/resemble-enhance)). That makes it waveform resynthesis.
- VoiceFixer uses a "speaker-independent neural vocoder" at 44.1 kHz with 128 mel bins ([README](https://github.com/haoheliu/voicefixer)).
- Sidon: "a vocoder trained to synthesise restored waveforms" from cleansed w2v-BERT 2.0 features ([README](https://github.com/sarulab-speech/Sidon)). The Miipher reproduction uses HiFi-GAN; the original Miipher used WaveFit ([miipher README](https://github.com/Wataru-Nakata/miipher)).

### Inferences
- With `--compensate-delay`, DeepFilterNet output should be sample-aligned to input, give or take resampling filter delay. Verify this empirically by cross-correlating the input and output, and by checking that REAPER epochs on the output land within ±1 sample of the originals.
- The SNR > 20 dB rule is decisive for LJSpeech. On clean audiobook speech most frames will be ERB-gain-only, so DeepFilterNet acts as a 32-band time-varying EQ/gate that keeps phase. That is low-risk for epochs, but it also means little artifact removal is happening.
- After any vocoder-based restoration, REAPER must be rerun, and diphone boundaries derived from the old alignment must be rechecked. Vocoder phase can also make epoch detection less reliable: GAN vocoders are known for phase/periodicity artifacts, which PSOLA tends to amplify into a "metallic" buzz.
- None of these models target the specific MP3 artifacts (pre-echo, spectral holes, "birdies"). A noise suppressor trained on additive noise may treat MP3 holes as speech and leave them, or treat the shimmer as noise and gate it.

### Gaps
- Exact RNNoise algorithmic delay and whether `rnnoise_demo` compensates it were not verified.
- No source measured GCI/epoch preservation through any of these models. That needs an experiment.

## Q3. How interpretable are they? Can gains be exported, clamped, or distilled to a deterministic table?

### Takeaway
DeepFilterNet and RNNoise expose physically meaningful intermediate outputs: 32 ERB gains plus DF coefficients, or band gains plus a pitch-filter strength. These can be logged per frame, clamped (for example, a floor so breaths and fricatives are never gated), or replaced by a deterministic rule. Generative restorers have no comparable control surface.

### Cited Findings
- DeepFilterNet's two-stage split is explicit in the paper: envelope via ERB gains, periodicity via DF. Each decoder can be disabled independently based on predicted local SNR ([arXiv:2305.08227](https://arxiv.org/pdf/2305.08227)).
- DeepFilterNet ships a Rust real-time implementation (libDF, `tract` inference), a C header via cbindgen, and a LADSPA plugin ([repo tree](https://github.com/Rikorose/DeepFilterNet); [arXiv:2305.08227](https://arxiv.org/pdf/2305.08227)).
- AUSoundIsolation exposes a wet/dry mix and nothing more, per an unofficial reverse-engineering project ([QuietNow](https://github.imc.re/spotlightishere/QuietNow/issues/1)).

### Inferences
- Practical plan: run DeepFilterNet in Python, hook the ERB-decoder output to dump G_erb(k, b) for every frame, and inspect the distribution per phone class against the LJSpeech alignment. If the gains on clean speech are near-unity except in pauses, the learned processing reduces to a noise gate. A deterministic Wiener/spectral-subtraction rule over the same 32 ERB bands, with a fixed gain floor, could replace it and ship as a deterministic build step with no neural dependency.
- Distillation into a table is plausible for the ERB stage, for example a lookup of gain versus per-band a-posteriori SNR, because it is a real per-band gain. The DF stage (5 complex taps × 96 bins, conditioned on context) is not table-able in a meaningful way.
- RNNoise's gains are similarly exportable, from the C struct after `compute_rnn`, and the codebase is small enough to fork.

### Gaps
- No published work found that distills DeepFilterNet or RNNoise gains into a fixed table. That would be original work.

## Q4. Sample rate support and resampling implications for 22.05 kHz LJSpeech

### Takeaway
Nothing in the license-clean, interpretable set runs natively at 22.05 kHz. RNNoise and DeepFilterNet require 48 kHz, and MetricGAN+, GTCRN and FRCRN are 16 kHz. Upsampling 22.05 to 48 kHz is lossless in band content: the model sees empty spectrum above 11.025 kHz. Downsampling to 16 kHz discards real speech content.

### Cited Findings
- `deep-filter`: "only wav files with a sampling rate of 48kHz are supported" ([README](https://github.com/Rikorose/DeepFilterNet)).
- RNNoise operates on raw 16-bit mono PCM at 48 kHz ([README](https://github.com/xiph/rnnoise)).
- VoiceFixer and Resemble Enhance output 44.1 kHz ([VoiceFixer README](https://github.com/haoheliu/voicefixer); [Resemble README](https://github.com/resemble-ai/resemble-enhance)).
- A 48 kHz bandwidth-extended LJSpeech already exists. Alibaba's "LJSpeech-1.1-48kHz" was produced with a MossFormer2-based super-resolution model (HiFi-SR) from ClearerVoice-Studio, and is licensed Apache-2.0 on the Hub ([HF dataset card](https://huggingface.co/datasets/alibabasglab/LJSpeech-1.1-48kHz); [ClearerVoice paper](https://arxiv.org/html/2506.19398v1)).

### Inferences
- For DeepFilterNet or RNNoise: upsample with a high-quality linear-phase resampler (for example soxr VHQ), process, then downsample back to 22.05 kHz. A linear-phase resampler adds a constant delay that can be compensated exactly, so epochs survive.
- The bands above 11 kHz are empty in LJSpeech, and both models were trained on full-band speech. ERB bands above 11 kHz will see "silence" and may get extreme gains. That doesn't matter after downsampling, but it can bias the SNR estimate that gates the DF stage. Clamp or ignore those bands when inspecting.
- The Alibaba 48 kHz LJSpeech is generative super-resolution, so its waveforms are resynthesized at least above 11 kHz, and possibly altered below. Check its low band against the original before treating it as "LJSpeech plus air". The Apache-2.0 label is the uploader's. The underlying LJSpeech is public domain.

### Gaps
- Whether HiFi-SR keeps the original 0 to 11 kHz waveform bit-exact (band-splice) or regenerates it was not established.

## Q5. Quality evidence, TTS-corpus use, and failure modes

### Takeaway
There is direct evidence that restoring LJSpeech helps neural TTS: Google's Miipher produced "LJspeech-R", which improved TTS output with no other changes. That restored set has not been released. Restored TTS corpora that are publicly licensed exist: LibriTTS-R is CC BY 4.0, and the 48 kHz super-resolved LJSpeech is Apache-2.0. Benchmark numbers for denoisers are on additive-noise sets (VoiceBank+DEMAND, DNS). They say little about clean, MP3-coded audiobook speech.

### Cited Findings
- Miipher was applied to LJSpeech to make LJspeech-R. Training TTS on it with no model or hyperparameter changes improved quality. The page reports no quantitative metrics and gives no release information ([Miipher page](https://google.github.io/df-conformer/miipher/)).
- Miipher failure modes: under severe distortion "some words are not restored" even with w2v-BERT features, and restoration without text conditioning is less reliable ([Miipher page](https://google.github.io/df-conformer/miipher/)).
- LibriTTS-R (sound-quality-improved LibriTTS) is licensed CC BY 4.0 ([OpenSLR SLR141](https://www.openslr.org/141/)). It matches LibriTTS one-to-one with improved quality ([LibriTTS-R overview](https://www.alphaxiv.org/overview/2305.18802)).
- Sidon claims restoration "comparable to Miipher" and up to 500× faster than real time on one GPU, and reports that TTS trained on Sidon-cleansed ASR corpora improves zero-shot quality. The abstract has no DNSMOS/NISQA numbers ([arXiv:2509.17052](https://arxiv.org/abs/2509.17052)).
- DeepFilterNet claims to "match state-of-the-art speech enhancement benchmarks" with a real-time factor of 0.19, single-threaded, on an i5-8250U ([arXiv:2305.08227](https://arxiv.org/pdf/2305.08227)).
- CleanUNet's checkpoints "are not trained to remove reverb" ([README](https://github.com/NVIDIA/CleanUNet)).
- VoiceFixer has been used to clean crowdsourced audio for TTS ([arXiv:2410.13357](https://arxiv.org/pdf/2410.13357)).

### Inferences
- Expected failure modes for this corpus. Noise suppressors may attenuate breaths, low-level fricatives (/f/, /θ/, /h/) and word-final decays, which are exactly the material diphone joins depend on. A gain floor is mandatory. Generative restorers risk timbre and formant drift, smoothing of jitter and shimmer, hallucinated or "vocoded" periodicity, and occasional word or phoneme corruption (Miipher's own admission). For concatenative TTS, any per-utterance inconsistency in timbre creates audible joins.
- "Metallic" output in a PSOLA unit-selection system is more often caused by phase mismatch at joins, epoch errors, or over-modification of F0/duration than by the source audio. Cleaning the corpus may not fix it. An A/B with identical unit selection on original versus cleaned audio is needed before committing.

### Gaps
- No PESQ/DNSMOS benchmark found on MP3-coded clean speech, the relevant degradation, for any candidate.
- I did not retrieve verified VoiceBank+DEMAND tables for DFN1/2/3, Meta Denoiser, MetricGAN+, SEGAN, CleanUNet, PercepNet or RNNoise this session (PDF extraction got architecture text only). Recalled ballparks such as SEGAN PESQ ~2.2 and DFN3/MetricGAN+ ~3.1 to 3.2 are unverified and should not be quoted.
- LJSpeech-R (Miipher) public availability: none found.
- No open, speech-trained, permissively licensed MP3/AAC artifact-removal network was found. Apollo is music-only and CC-BY-SA ([Apollo](https://github.com/JusperLee/Apollo)). Earlier codec-enhancement GAN work exists without released code ([arXiv:2001.09653](https://arxiv.org/pdf/2001.09653)).

## Q6. Offline feasibility on an M2 / 16 GB, and Swift portability

### Takeaway
RNNoise and DeepFilterNet will process 24 h of audio on CPU in roughly an hour or less, with tiny memory footprints, and both have native (C, Rust) inference paths that Swift can call. The w2v-BERT-based restorers (Sidon) and diffusion BWE (AudioSR, NU-Wave 2) are feasible on MPS, but slow, memory-hungry and impractical to port.

### Cited Findings
- DeepFilterNet's real-time factor is 0.19 single-threaded on a notebook i5-8250U, using Rust plus `tract` ([arXiv:2305.08227](https://arxiv.org/pdf/2305.08227)). The repo ships `libDF`, a `cbindgen.toml` C-header config and a LADSPA plugin ([repo tree](https://github.com/Rikorose/DeepFilterNet)).
- RNNoise is a C library built with autotools. Its README recommends SIMD (AVX2/SSE4.1) on x86 ([README](https://github.com/xiph/rnnoise)).
- CleanUNet checkpoints are ~177 MB each, and its denoise script uses a GPU ([README](https://github.com/NVIDIA/CleanUNet)).
- Sidon requires PyTorch ≥ 2.8 and was benchmarked on a CUDA GPU ([README](https://github.com/sarulab-speech/Sidon); [arXiv:2509.17052](https://arxiv.org/abs/2509.17052)).

### Inferences
- DeepFilterNet time: 24 h × 0.19 RTF ≈ 4.6 h on one older x86 core. On an M2 performance core it is likely faster, and the clips parallelize trivially across files, so expect well under an hour with 4 to 8 processes. Memory per process is tens of MB. This needs measurement before it is quoted as fact.
- RNNoise: smaller still. Expect minutes to tens of minutes for 24 h, single-threaded on M2 (NEON). Porting to Swift means wrapping the C as a SwiftPM C target. It is already C, and BSD-3 is MIT-compatible.
- DeepFilterNet in Swift: link `libDF` through its C API (Rust staticlib), or export the ONNX graphs to Core ML. Since cleaning is a one-time offline step, a Python run is simplest. A Swift port matters only if the gains will be recomputed in the shipping build.
- Sidon/Resemble/VoiceFixer on M2 MPS: w2v-BERT 2.0 is ~600M params (recalled), which fits in 16 GB in fp16/fp32 with batch size 1. Throughput on MPS is unknown. Budget hours to a day for 24 h of audio, and cap concurrency to avoid memory pressure (the user's host has crashed under oversized models before).
- Apple AUSoundIsolation: runs natively and quickly via AVAudioEngine offline rendering on macOS 13+. But the model is opaque, changes with OS updates (non-reproducible builds), and its output-use terms were not found.

### Gaps
- No measured M2 throughput for any candidate. Run a 10-minute benchmark per candidate before choosing.
- Core ML conversion status of DeepFilterNet3 (ONNX export exists in the repo's tooling per its tract use) was not verified.
