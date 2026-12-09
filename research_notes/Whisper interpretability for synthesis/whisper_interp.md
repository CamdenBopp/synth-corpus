# Whisper interpretability for synthesis

Scope: mechanistic interpretability of Whisper (plus wav2vec 2.0 / HuBERT where Whisper work is thin), and whether any of it can become deterministic rules, targets or cost functions for a pure-Swift, no-neural-net-at-runtime TTS engine. Research date 2026-12-07. Licenses checked via the GitHub API (`license.spdx_id`) and Hugging Face model cards where stated.

## 1. What mechanistic interpretability work exists on Whisper?

### Takeaway
There is a small but real body of work: one 2023 founding blog/LessWrong study on Whisper tiny, a 2024 Mozilla Builders SAE project, and a 2025-2026 wave of papers (logit lens/patching, three SAE papers, hallucination steering). Released SAE weights exist for Whisper small, large-v3 and large-v3-turbo (MIT). Almost all of it is about *what fires on which phone/word/noise*, found by ranking real audio clips; none of it publishes quantitative acoustic characterizations (formant ranges, VOT thresholds) of features.

### Cited Findings
Founding work (2023)
- Ellena Reid, "Interpreting OpenAI's Whisper", blog 5 Sep 2023, LessWrong post 24 Sep 2023; SERI MATS Summer 2023 under Lee Sharkey. Model: Whisper tiny (39M). — [blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html); [LessWrong](https://www.lesswrong.com/posts/thePw6qdyabD8XR4y/interpreting-openai-s-whisper)
- Findings: encoder MLP neurons and residual-stream SAE features are phoneme-like, e.g. `encoder.blocks.2.mlp.1` neuron 0 = /m/, neuron 1 = sh/ch (also j at lower activation), neuron 3 = c/g; SAE block 3 idx 131 = /r/, idx 1 = /n/, idx 2 = /p/; block 2 idx 6 = /l/. Neurons are polysemantic at lower activation levels. — [blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html)
- Encoder attention is highly local in time: restricting each frame to k nearby frames barely hurts output at k=75 (10x reduction from 750 at the attention's frame rate), degrades at k=50, leaves a fragment at k=20, empty at k=10. Replacing ~1 s of encoder embeddings with padding embeddings deletes the corresponding words. — [blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html)
- Decoder acts as a weak bigram LM; token embeddings cluster by sound as well as meaning ("rug" near "lug", "mug", "tug"). — [blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html)
- Method was dataset-example ranking (max-activating 2 s clips, amplified around the peak so the phone is audible), not optimization-based feature visualization; the author flags that as a limitation. — [blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html)
- Code: github.com/er537/whisper_interpretability. No LICENSE file in repo root and GitHub reports no SPDX license (so: all rights reserved by default; do not copy code). — [repo](https://github.com/er537/whisper_interpretability) (verified via GitHub API 2026-12-07)
- An AAAI paper credits Reid (2023) as the first large-scale interpretability analysis of Whisper. — [AAAI](https://ojs.aaai.org/index.php/AAAI/article/view/41073/45034) (from search snippet; full text not read)

Mozilla Builders / FREUD (2024)
- Konstantine Sadov, "Feature Discovery in Audio Models", 1 Dec 2024. Single-neuron analysis on Whisper tiny block 2 MLP; L1 and TopK SAEs on tiny block 2 residual; L1 SAE on large-v3; TopK SAE on large-v1 block 16 (AudioSet). — [Mozilla Builders](https://builders.mozilla.org/insider-whisper/)
- Example features: tiny TopK SAE 0 = /w/, 2666 = /m/, 4985 = /r/, 3855 = /p,b/, 2523 = mic/mouth noise; large-v3 L1 SAE 35568 = /t,d/, 3361 = /s/; positional features for recording start, speech onset after silence; feature 7744 fires on comma-like word gaps, and amplifying it inserted commas into transcripts. — [Mozilla Builders](https://builders.mozilla.org/insider-whisper/)
- Code: github.com/ksadov/whisper-interp (also ksadov/freud), **MIT**; checkpoints in HF collection `cherrvak/whisper-sparse-autoencoders`. — [repo](https://github.com/ksadov/FREUD); [HF collection](https://huggingface.co/collections/cherrvak/whisper-sparse-autoencoders-673bbfc58f51fde3c5b23754) (license of the HF checkpoints not checked)

2025-2026 papers
- Glazer et al. (aiOla / Bar-Ilan / Hebrew U.), "Beyond Transcription: Mechanistic Interpretability in ASR", arXiv 2508.15882, 21 Aug 2025: adapts logit lens, linear probing, activation patching to ASR; finds encoder-decoder interactions responsible for repetition hallucinations and semantic biases encoded in acoustic representations. The abstract page does not list model sizes or code. — [arXiv](https://arxiv.org/abs/2508.15882)
- Aparin, Sadekova, Rukhovich, Yermekova, Kushnareva, Popov, Kuznetsov, Piontkovskaya, "AudioSAE: Towards Understanding of Audio-Processing Models with Sparse AutoEncoders", arXiv 2602.05027, Feb 2026, EACL 2026 main. SAEs on every encoder layer of Whisper and HuBERT; >50% of features stable across seeds; features cover acoustic/semantic info and events like laughter and whispering; ablating 19-27% of features erases a concept; features correlate with human EEG during speech perception; steering cut Whisper false speech detections by 70% with negligible WER increase. Paper CC BY 4.0. — [arXiv](https://arxiv.org/abs/2602.05027)
- AudioSAE release: code github.com/audiosae/audiosae_demo, **MIT** (inference + interp utilities; training/steering/probing code "intentionally not included"). Checkpoints: BatchTopK SAEs, 8x expansion, k=50, ~2.8k hours of mixed speech/music/environmental audio; HuBERT-base (6144, L1-12), HuBERT-large (8192, L1-24), Whisper-small (6144, L1-12), Whisper-large-v3 and large-v3-turbo (10240, L1-32). HF card `Egorgij21/Audio-SAE-Whisper-large-v3` declares `license: mit`. No phonetic features are documented; only speech/sounds/music labeling. — [GitHub](https://github.com/audiosae/audiosae_demo); [HF card](https://huggingface.co/Egorgij21/Audio-SAE-Whisper-large-v3)
- Pluth, Houghton, Zhou, Gurbani (Vail Systems; U. Oregon), "On the Interpretability of Whisper Encodings Using Sparse Autoencoders" (v1 title "Mechanistic Interpretability of ASR models using Sparse Autoencoders"), arXiv 2605.12225, v2 17 Jul 2026. Whisper base, final encoder layer, TopK SAE 512 -> 16,000 latents, K=45, ~200M frames, 1 A100. — [arXiv v2](https://arxiv.org/html/2605.12225v2)
  - Phonetic latent example: 6373 = diphone R UW1 (precision 87.8%, recall 68.4%); appendix lists phone latents for fricatives (/s/, /S/, /v/), stops (/k/, /t/, /b/, /p/), nasals (/n/, /m/, /N/), /r/, /l/, /tS/, /O/, /i/; some phonetic labels (/T/, short-i, long-A) judged wrong. Auto-labeling 76% accurate on a hand-checked subset. Noise latent 15019: 98.1% precision / 99.8% recall separating ESC-50 noise from speech. — [arXiv v2](https://arxiv.org/html/2605.12225v2)
  - Steering: the phonetic latent (R UW1) produced no clean substitution in either direction; lexical/morphological latents ("nothing", "he", -ly, numbers, profanity) steered successfully when added. — [arXiv v2](https://arxiv.org/html/2605.12225v2)
  - Paper license CC BY-NC-ND 4.0. Stated code repo github.com/znhoughton/sae-whisper-rtc-2026 returned **404** on the GitHub API (2026-12-07): unverified/private. — [arXiv v2](https://arxiv.org/html/2605.12225v2)
- "Whisper Hallucination Detection and Mitigation via Hidden Representation Steering and Sparse AutoEncoders", arXiv 2606.07473, Jun 2026; and "Reducing Hallucinated Transcripts in Whisper via Hallucination Space Projection", arXiv 2609.04561. Both target hallucination, not phonetics. — [arXiv 2606.07473](https://arxiv.org/pdf/2606.07473); [HF papers 2609.04561](https://huggingface.co/papers/2609.04561)
- Related, not Whisper: "Interpreting and Steering a Text-to-Speech Language Model with Sparse Autoencoders" (arXiv 2606.10029) and "Sparse Autoencoders for Interpretable Emotion Control in Text-to-Speech" (arXiv 2606.01479) apply SAEs to neural TTS LMs. — [HF papers 2606.10029](https://huggingface.co/papers/2606.10029); [HF papers 2606.01479](https://huggingface.co/papers/2606.01479)
- Hobbyist HF repos named `mhlongoke91/Whisper_SAE_*` are actually Trainer fine-tunes of whisper-base (apache-2.0 card, "More information needed"), not usable SAE releases. — [HF card](https://huggingface.co/mhlongoke91/Whisper_SAE_base)

Probing studies (where things live in layers)
- Mojarad & Tang, arXiv 2606.23948 (Jun 2026): layer-wise probing of Whisper-small encoder vs wav2vec 2.0 for consonant-cluster reduction in AAE. Whisper shows a rising-then-plateau curve; segmental restoration probe peaks around layer 9 at ~94-96% (Whisper-small) vs ~93-95% (wav2vec 2.0). It does not itself probe place/manner/voicing. — [arXiv](https://arxiv.org/html/2606.23948v1)
- Whisper-Medium probing on dysarthric speech finds mid encoder layers (13-15) most informative; a whisper-small voice-cue probe finds pitch, loudness and speaking rate strongest in the first couple of layers. — [arXiv 2510.04219](https://arxiv.org/pdf/2510.04219); [HF Noobbbbb/whisper-small-voice-cues](https://huggingface.co/Noobbbbb/whisper-small-voice-cues) (from search snippets; not read in full)
- Tanibata, Takahashi, Ouchi, Sakti (NAIST), arXiv 2611.11249 (Nov 2026), HuBERT-Base and wav2vec 2.0-Base: absolute F0 best at layer 1 at every checkpoint (R^2 0.89 HuBERT, 0.92 wav2vec 2.0); phoneme identity peaks mid-upper (HuBERT L9, w2v2 L7-8; macro-F1 0.76 / 0.83); lexical stress mild mid-layer peak (macro-F1 ~0.87); per-class phoneme F1 (HuBERT) nasals 0.82, fricatives 0.81, affricates 0.78, vowels/approximants 0.75, plosives 0.71. — [arXiv](https://arxiv.org/html/2611.11249)

### Inferences
- The consistent picture: low layers carry acoustic surface (F0, loudness, rate), mid layers carry phonetic categories, top layers carry lexical/semantic and positional/language features. For a synthesizer, mid encoder layers are the relevant "perceptual phonetic" space.
- Every phone-level feature found so far was discovered by ranking real audio, so each feature's "meaning" is a label on a cluster of real tokens, not a parametric acoustic description.

### Gaps
- Could not verify the 2605.12225 code repo (404). Did not read the full text of 2508.15882 (models used unknown). License of the `cherrvak` HF SAE checkpoints not checked.
- Found no Whisper study that probes formants (F1/F2/F3), VOT, or nasality as continuous acoustic variables inside the network.

## 2. Which interpretable features map to classical phonetics, and are any quantitative enough to be synthesis rules?

### Takeaway
Found: phone-identity detectors (/m/, /n/, /s/, sh/ch, /r/, /l/, /p,b/, /t,d/, diphones), noise/silence/onset detectors, positional and language features. Not found: any published Whisper feature characterized in acoustic units (Hz, ms, dB). The only quantitative cue-level result is behavioral (Whisper's VOT category boundaries), and it shows Whisper is *less* human-like than classic perception data. Nothing published is ready to transcribe into a rule table.

### Cited Findings
- Phone-identity features in Whisper tiny / base / large-v3 (lists above): /m/, /n/, /N/, /s/, /S/, sh/ch, /v/, /r/, /l/, /p,b/, /t,d/, /k/, /tS/, /i/, /O/, diphone R UW1. Groupings like /p,b/ and /t,d/ (place shared, voicing merged) and sh/ch/j (place shared, manner/voicing merged) appear in single features. — [Mozilla Builders](https://builders.mozilla.org/insider-whisper/); [Reid blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html); [arXiv 2605.12225v2](https://arxiv.org/html/2605.12225v2)
- 2605.12225 reports no formant, pitch or other acoustic measurement of its latents; manner/place/voicing/nasality appear only indirectly via phone-specific latents; prosody not studied. — [arXiv 2605.12225v2](https://arxiv.org/html/2605.12225v2)
- Whisper VOT behavior: Jang & Hatcher, Phonetics and Speech Sciences 18(1), Mar 2026. Whisper small (v2), 0-70 ms VOT continuum in 5 ms steps, transcription-based classification, logistic fit. Mean boundary ~28.2 ms; per condition e.g. voiced alveolar 45.0/52.6 ms, voiceless bilabial 5.3/12.6 ms (IP/word contexts). Identification curves were shallower than human categorical curves, and Whisper did not show the human ~5-10 ms rightward boundary shift after an intonational phrase boundary. — [eksss.org](https://www.eksss.org/archive/view_article?pid=pss-18-1-65)
- No paper found that does a direct F1/F2 probe across Whisper layers; HuBERT/w2v2 vowel embeddings reportedly resemble F1-F2 vowel space in 2D projections, but only in an informal blog post. — [Medium](https://medium.com/@kabita.thaoroijam/self-supervised-speech-models-a-new-age-of-phonetic-analysis-394db2e9333c) (low-quality source; treat as anecdote)
- SSL features (HuBERT) are highly correlated with EMA articulator positions: a simple linear map from SSL features reconstructs articulation (SPARC). — [arXiv 2406.12998](https://arxiv.org/html/2406.12998v4)
- Lavechin & Hueber (EMNLP 2025): wav2vec 2.0 intermediate layers (best around 6-8) give articulatory trajectories that correlate with human EMA and discriminate place of articulation; lower layers ~ MFCC-level performance. — [ACL Anthology](https://aclanthology.org/2025.emnlp-main.1217.pdf)

### Inferences
- A feature labeled "/m/" tells you *Whisper hears an /m/ here*, not *what F1/F2/antiformant values make an /m/*. Converting a feature into a rule needs a second, synthesizer-side experiment: sweep synthesizer parameters (e.g. Klatt F1/F2, nasal pole/zero, VOT, burst amplitude) and record where a given SAE feature or linear phone probe switches on. That is a classic perceptual-boundary experiment with Whisper as the listener. It is feasible and cheap but has not been published for Whisper.
- The VOT study is a warning: Whisper's category boundaries are shallow and context-insensitive in ways humans are not. Rules distilled from Whisper may encode Whisper-specific shortcuts, so classical human-perception literature (Klatt 1980/1990, Stevens' "Acoustic Phonetics", Lisker & Abramson VOT) remains the better source for rule values; Whisper is better used to check them.
- Note on frame rate: Whisper's encoder runs at 50 frames/s (20 ms per frame). Features sit on that grid, so sub-20 ms cues (burst transients, VOT differences of a few ms) are only visible through how they shift a frame's activation, not as separate events. (Inference from Whisper's 30 s / 1500-frame encoder; not stated in the sources above.)

### Gaps
- No published quantitative feature-to-acoustics mapping (formant ranges, nasality, frication spectra, burst, stress) for Whisper. If the project needs this, it must run the sweeps itself.

## 3. Inverting or "dreaming" ASR models: does it produce intelligible speech?

### Takeaway
Raw gradient inversion of a recognizer gives noisy, barely intelligible audio; it works only with a strong prior (a vocoder/generator, or a constrained synthesizer). No one has published activation-maximization "dreams" from Whisper. The productive version of this idea is "analysis-by-synthesis through a constrained synthesizer", which has reached ~15% WER with an articulatory model and wav2vec 2.0 features.

### Cited Findings
- Chorowski, Weiss, Saurous, Bengio, "On Using Backpropagation for Speech Texture Generation and Voice Conversion", ICASSP 2018 (arXiv 1712.08363): turned a convolutional CTC ASR net into a generator by optimizing waveform samples (or a linear spectrogram + Griffin-Lim) to match activations/statistics; can produce babble or re-voice an utterance; reconstructions from a fully connected layer were "very noisy and barely intelligible" (per search summary of the PDF). — [arXiv](https://arxiv.org/abs/1712.08363)
- "Towards Debugging Deep Neural Networks by Generating Speech Utterances" (2019): activation maximization directly on a speech classifier produced unnatural features; adding a natural-speech prior (deep generator + WaveNet) was needed. — [arXiv 1907.03164](https://arxiv.org/html/1907.03164)
- Whisper-specific feature visualization to date is dataset-based only (max-activating real clips; FREUD mel-spectrogram viewer); no optimization-based Whisper feature visualization found. — [Reid blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html); [FREUD](https://github.com/ksadov/FREUD)
- Model inversion of a speaker recognizer (SincNet) by gradient descent can synthesize speech samples for a speaker (attack framing). — [arXiv 2301.03206](https://arxiv.org/pdf/2301.03206)
- Survey: unconstrained activation maximization usually yields uninterpretable inputs. — [arXiv 1904.08939](https://arxiv.org/pdf/1904.08939)
- Lavechin & Hueber, "From perception to production: how acoustic invariance facilitates articulatory learning in a self-supervised vocal imitation model", EMNLP 2025: feature extractor -> inverse model -> articulatory parameters -> synthesizer; only the inverse model is trained, by minimizing cosine distance between SSL features of target and imitation. WER (measured with Whisper) is U-shaped across wav2vec 2.0 layers: 40-53% for layers 0-2, best ~15% at layer 7, 25-35% for top layers. Layers with less speaker information gave better articulatory learning. — [ACL Anthology](https://aclanthology.org/2025.emnlp-main.1217.pdf) (text extracted from PDF)
- SPARC (Cho, Wu, Prabhune, Agarwal, Anumanchipalli; IEEE JSTSP Dec 2024): analysis model infers articulatory (EMA-like) features from audio via SSL features; a neural synthesizer turns them back into speech near original intelligibility. Repo Berkeley-Speech-Group/Speech-Articulatory-Coding has **no LICENSE file** (GitHub API: no SPDX). — [arXiv](https://arxiv.org/html/2406.12998v4); [repo](https://github.com/Berkeley-Speech-Group/Speech-Articulatory-Coding)
- Differentiable articulatory work: "Differentiable Articulatory Copy-Synthesis of Biphonic Singing" (arXiv 2606.04943) says gradient-based copy-synthesis can keep control parameters meaningful; "Convolutional VocalTrax" (arXiv 2611.17181) and "Reconstructing the Vocal Tract with Differentiable Acoustic Simulation" (arXiv 2609.36737) build differentiable vocal-tract simulators. — [2606.04943](https://arxiv.org/pdf/2606.04943); [2611.17181](https://arxiv.org/pdf/2611.17181); [2609.36737](https://arxiv.org/pdf/2609.36737) (from search snippets)

### Inferences
- "Dreaming" an /m/ out of Whisper with free waveform/spectrogram parameters will likely produce an adversarial pattern, not a nasal murmur. Constrain the search space to the project's own synthesizer parameters (Klatt-style formants/bandwidths/source, or unit-selection choices) and the optimization result *is* a deterministic parameter table. The Lavechin & Hueber result suggests mid-layer features are the right target, and that the most speaker-invariant layers help.
- Whisper's encoder needs gradients through a 30 s padded window; with a non-differentiable Swift synthesizer, derivative-free search (CMA-ES, Nelder-Mead, coordinate sweeps) over a few dozen parameters per phone is the practical route, run offline in Python with Whisper as the scorer.

### Gaps
- No published Whisper-specific inversion or activation-maximization result; intelligibility of such audio is unknown.

## 4. ASR as an offline judge or cost function for a deterministic synthesizer

### Takeaway
Using Whisper as an evaluator/reward is mainstream: neural TTS papers use Whisper-large-v3 WER as a GRPO reward, and wav2vec 2.0 feature distance has been used to fit articulatory parameters. The known failure: optimizing for WER alone collapses prosody toward monotone. No published work fits Klatt parameters or unit-selection weights against Whisper, so the project would be first-of-kind, but every piece of the method exists.

### Cited Findings
- TTS GRPO with Whisper-large-v3 WER reward (exponentially normalized) in TTS-1; multi-reward GRPO combining Whisper CER/WER with speaker similarity and prosody; F5R-TTS reports 29.5% relative WER reduction. — [TTS-1 report arXiv 2507.21138](https://arxiv.org/pdf/2507.21138); [Multi-Reward GRPO arXiv 2511.21270](https://arxiv.org/html/2511.21270v1); [F5R-TTS arXiv 2504.02407](https://arxiv.org/pdf/2504.02407v1)
- CER/NLL-driven GRPO improves intelligibility but suppresses prosodic variation, often to near-monotone speech; adding speaker similarity destabilized training. — [arXiv 2509.18531](https://arxiv.org/html/2509.18531v1)
- Frozen Whisper-medium encoder has been used as a perceptual loss for a speech-enhancement front end, but was dropped because it slowed training considerably. — [arXiv 2601.12436](https://arxiv.org/pdf/2601.12436) (from search snippet)
- Articulatory imitation with wav2vec 2.0 feature cosine loss reaches ~15% Whisper-measured WER at layer 7. — [ACL Anthology](https://aclanthology.org/2025.emnlp-main.1217.pdf)
- DDSP review: plain spectral losses poorly optimize some synth parameters (e.g. oscillator frequency), motivating perceptual/parameter-reweighted losses. — [arXiv 2308.15422](https://arxiv.org/pdf/2308.15422)
- Klatt parameters (KLSYN88) interact (e.g. F1 bandwidth depends on glottal opening; spectral tilt TL), which matters for any automated fitting. — [Journal of Phonetics](https://www.sciencedirect.com/science/article/pii/S0095447019303109/pdf?md5=7f4cf0d692c20430fe7e67047c73e762&pid=1-s2.0-S0095447019303109-main.pdf)
- No paper found that optimizes Klatt or VocalTractLab parameters directly against a Whisper or SSL feature loss (search came up empty for that exact combination). — (negative search result; see [search context](https://arxiv.org/pdf/2611.17181))

### Inferences
- Recommended cost design for the project: (a) Whisper WER/CER on held-out sentences as the top-line intelligibility metric; (b) per-phone distance in a mid encoder layer (or AudioSAE feature activations) between synthesized and natural recordings of the same phone/diphone, which gives a dense, local signal instead of a sparse WER; (c) explicit prosody terms measured by classical tools (F0 contour, duration) so the optimizer cannot flatten intonation. Lock the result into fixed tables; Whisper never ships.
- For unit selection, Whisper encoder distance can serve as an offline-learned join/target cost: compute it for candidate units at build time, then distill into fixed weights or a lookup table.
- Guard against overfitting to Whisper: hold out a second judge (e.g. a wav2vec 2.0 / HuBERT CTC model, or a different Whisper size) and human listening. Adversarial-style artifacts that only fool one model are a known risk of model-guided optimization (inference from the activation-maximization results in section 3).

### Gaps
- No published numbers on how well Whisper WER correlates with human intelligibility/naturalness for formant or concatenative synthesis specifically (all reward work is on neural TTS).

## 5. Practical tooling, licenses and M2 / 16 GB feasibility

### Takeaway
Whisper code and weights are MIT, and the main interp tools are MIT. On an M2 with 16 GB, tiny through medium are comfortable to instrument (forward hooks, SAE encoding, probing); large-v3/turbo forward passes fit; backprop through large-v3 is tight and should be avoided or done with short windows.

### Cited Findings
Licenses (SPDX)
- openai/whisper: **MIT**; README states "Whisper's code and model weights are released under the MIT License." — [GitHub](https://github.com/openai/whisper) (verified via API/README 2026-12-07)
- Hugging Face `openai/whisper-large-v3` model card declares `license: apache-2.0` (differs from the GitHub MIT statement; the conservative reading is that the OpenAI-distributed weights are MIT and the HF-converted repo is Apache-2.0; both are permissive). — [HF card](https://huggingface.co/openai/whisper-large-v3)
- audiosae/audiosae_demo: **MIT**; HF Audio-SAE checkpoints: **MIT** (card). — [GitHub](https://github.com/audiosae/audiosae_demo); [HF](https://huggingface.co/Egorgij21/Audio-SAE-Whisper-large-v3)
- ksadov/whisper-interp (FREUD): **MIT**. — [GitHub](https://github.com/ksadov/FREUD)
- openai/sparse_autoencoder (TopK SAE code used by 2605.12225): **MIT**. — [GitHub](https://github.com/openai/sparse_autoencoder)
- SAELens: **MIT**; TransformerLens: **MIT** (both LM-centric; would need adaptation for Whisper). — [SAELens](https://github.com/jbloomAus/SAELens); [TransformerLens](https://github.com/TransformerLensOrg/TransformerLens)
- whisper.cpp: **MIT**; WhisperKit (Apple Silicon/Core ML): **MIT**; ml-explore/mlx-examples (contains MLX Whisper): **MIT**. — [whisper.cpp](https://github.com/ggml-org/whisper.cpp); [WhisperKit](https://github.com/argmaxinc/WhisperKit); [mlx-examples](https://github.com/ml-explore/mlx-examples)
- er537/whisper_interpretability: **no license** (NOASSERTION/none). Berkeley-Speech-Group/Speech-Articulatory-Coding (SPARC): **no license**. Paper 2605.12225: CC BY-NC-ND 4.0; AudioSAE paper: CC BY 4.0. — [er537](https://github.com/er537/whisper_interpretability); [SPARC](https://github.com/Berkeley-Speech-Group/Speech-Articulatory-Coding)

Compute
- Whisper sizes: tiny 39M params (~1 GB VRAM per OpenAI), ..., turbo 809M (~6 GB); large is 1550M per the Whisper paper. — [openai/whisper README](https://github.com/openai/whisper)
- whisper.cpp inference memory: tiny ~273 MB, base ~388 MB, small ~852 MB, medium ~2.1 GB, large ~3.9 GB. — [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
- Published SAE training runs used datacenter GPUs (2605.12225: one A100 80 GB, ~200M frames, 9 epochs). — [arXiv 2605.12225v2](https://arxiv.org/html/2605.12225v2)

### Inferences
- On M2 16 GB (PyTorch MPS or MLX): tiny/base/small (39-244M) can be instrumented freely, including gradient-based input optimization and training small SAEs on a few million frames. Medium (769M) forward + hooks fine; input-gradient backprop probably fits in fp16. large-v3 (1.55B, ~3.1 GB fp16 / ~6.2 GB fp32 weights) forward with hooks fits; full-window backprop needs stored activations for 32 layers x 1500 frames plus attention maps (~20 heads x 1500^2 per layer), which by rough arithmetic is several GB more, so it is risky alongside the OS. Use the pre-trained AudioSAE checkpoints rather than training large SAEs locally. These are estimates, not measurements; measure peak RSS before committing, per the 16 GB budget.
- Practical stack: Python offline (openai-whisper or HF transformers + AudioSAE MIT checkpoints) for analysis/optimization; export only numeric tables to Swift. WhisperKit/whisper.cpp are useful if a Swift-side WER evaluation harness is wanted in dev/test only (never shipped in the synthesizer).

### Gaps
- No measured M2 numbers for Whisper backprop or SAE training found; all M2 figures above are estimates.

## 6. Honest assessment: "reverse Whisper into a generator" vs Whisper as evaluator

### Takeaway
A literal reversal is not supported by the evidence: Whisper's interpretable features are discrete phone/word/noise detectors found by example, not parametric acoustic recipes, and unconstrained inversion of recognizers yields noisy, barely intelligible audio. The feasible, high-value path is Whisper (and an SSL model) as an offline listener: a cost function to fit a constrained deterministic synthesizer's parameters, and a probe for perceptual category boundaries that then become fixed tables.

### Cited Findings
- Phone features found by ranking real clips; no acoustic-unit characterization published. — [arXiv 2605.12225v2](https://arxiv.org/html/2605.12225v2); [Reid blog](https://er537.github.io/blog/2023/09/05/whisper_interpretability.html)
- Steering a phonetic SAE latent did not produce clean phone substitution, while lexical latents did, which suggests the final encoder layer is more lexical than acoustic and is a poor handle for generation. — [arXiv 2605.12225v2](https://arxiv.org/html/2605.12225v2)
- Recognizer inversion without a prior is noisy/barely intelligible. — [arXiv 1712.08363](https://arxiv.org/abs/1712.08363); [arXiv 1907.03164](https://arxiv.org/html/1907.03164)
- Constrained analysis-by-synthesis with SSL features works (~15% WER, articulatory synthesizer). — [ACL Anthology](https://aclanthology.org/2025.emnlp-main.1217.pdf)
- Whisper's perceptual boundaries differ from humans' (shallow VOT curves, no prosodic boundary effect). — [eksss.org](https://www.eksss.org/archive/view_article?pid=pss-18-1-65)
- Whisper-WER-only optimization flattens prosody. — [arXiv 2509.18531](https://arxiv.org/html/2509.18531v1)

### Inferences
- Ranking of approaches for this project, most to least feasible:
  1. Whisper (multiple sizes) + a wav2vec 2.0/HuBERT model as offline evaluators: WER on test sentences, plus mid-layer feature distance to natural speech per phone/diphone. Low risk, immediately useful, standard practice.
  2. Offline parameter fitting: derivative-free optimization of Klatt-style targets (formants, bandwidths, durations, VOT, burst levels, nasal pole/zero) or unit-selection cost weights against cost (1), with prosody constraints and a held-out second judge. Output is a fixed table; no network ships. First-of-kind for Klatt, but each part is established.
  3. Perceptual-boundary mapping: sweep one cue at a time in the synthesizer and record where Whisper phone probes / AudioSAE features flip. Gives interpretable "Whisper hears /b/ below X ms VOT" tables. Useful as a sanity check against human data; don't trust it alone.
  4. Literal "dreaming" of speech from Whisper features. Research project with no published success on Whisper; expect adversarial, non-speech output unless constrained to the synthesizer's parameter space, at which point it collapses into approach 2.
- The deliverable "human-readable knowledge about how speech is perceived" exists far more completely in classical acoustic phonetics than in Whisper interp literature today. Whisper's best role is as a tireless listener that grades the rules, not as their author.

### Gaps
- Nobody has published a Whisper-in-the-loop fit of a formant or concatenative synthesizer, so expected gains (WER, naturalness) are unknown until tried.
