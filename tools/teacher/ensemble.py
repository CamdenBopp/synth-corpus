"""ensemble.py <teacher> <metadata.csv> <out corpus dir>
Renders id|raw|normalized lines with one permissively licensed reference
voice into <out>/wavs/<id>.wav plus a copy of the metadata. Offline teachers only: nothing from them ships in or runs
inside the synthesizer; only measurements of their audio (durations,
pitch) are used.

Only teachers whose whole runtime is permissively licensed are here.
VITS (its tokenizer calls the GPL phonemizer and espeak-ng), Kokoro
(espeak-ng fallback) and Piper (GPL) were measured once and removed; see
docs/direction.md.

Teachers:
  tacotron  speechbrain/tts-tacotron2-ljspeech + tts-hifigan-ljspeech
            (Apache 2.0), trained on LJSpeech
  linnet    VoxRT/LinnetTTS linnet-en-35m weights-v2 (Apache 2.0),
            voice linnet-en-f1; never trained on LJSpeech, so its
            held-out score is free of memorization
"""
import os
import sys
import wave

import numpy as np


def write(path, samples, rate):
    pcm = np.clip(np.asarray(samples, dtype=np.float32), -1, 1)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes((pcm * 32767).astype("<i2").tobytes())


def tacotron():
    import torch
    from speechbrain.inference.TTS import Tacotron2
    from speechbrain.inference.vocoders import HIFIGAN
    cache = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "build", "teacher", "models")
    t2 = Tacotron2.from_hparams(source="speechbrain/tts-tacotron2-ljspeech", savedir=os.path.join(cache, "tacotron2"))
    voc = HIFIGAN.from_hparams(source="speechbrain/tts-hifigan-ljspeech", savedir=os.path.join(cache, "hifigan"))

    def say(text):
        with torch.no_grad():
            mel, _, _ = t2.encode_text(text)
            wav = voc.decode_batch(mel)
        return wav.squeeze().cpu().numpy(), 22050
    return say


def linnet():
    import linnet_tts
    d = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "build", "teacher", "models", "linnet")
    model = linnet_tts.Model(os.path.join(d, "linnet-en-35m.fp16.safetensors"), os.path.join(d, "tokenizer.model"))
    voice = model.load_voice(os.path.join(d, "voices", "linnet-en-f1.npy"))

    def say(text):
        return model.synthesize(text, voice, temp=0.3, seed=0), model.sample_rate
    return say


TEACHERS = {"tacotron": tacotron, "linnet": linnet}

if __name__ == "__main__":
    name, metadata, out = sys.argv[1:4]
    if name not in TEACHERS:
        sys.exit(f"unknown teacher {name}; one of {', '.join(TEACHERS)}")
    os.makedirs(os.path.join(out, "wavs"), exist_ok=True)
    say = TEACHERS[name]()
    lines = [l.rstrip("\n") for l in open(metadata) if l.strip()]
    failed = 0
    for n, line in enumerate(lines):
        uid, _, text = line.split("|", 2)
        path = os.path.join(out, "wavs", uid + ".wav")
        if os.path.exists(path):
            continue
        try:
            samples, rate = say(text)
            write(path, samples, rate)
        except Exception as e:  # one bad line is recorded, not fatal
            failed += 1
            print(f"failed {uid}: {e}", file=sys.stderr, flush=True)
        if n % 100 == 0:
            print(n, "of", len(lines), flush=True)
    with open(os.path.join(out, "metadata.csv"), "w") as f:
        f.write("\n".join(lines) + "\n")
    print("done", len(lines) - failed, "rendered,", failed, "failed", flush=True)
