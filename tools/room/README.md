# Preset 9

The hybrid bundle already has the original audio and three timing tables.
Preset 9 adds a separate memory-mapped dry.pcm (about 3.54 GiB for LJSpeech).
Presets 1–8 keep using pool.pcm. The extension default is unchanged.

## Build from the repository root

Start with the [hybrid bundle](../../eval/alignment/README.md#hybrid-voice)
and its original LJSpeech 1.1 directory. The offline tool needs Python,
NumPy 2 and SciPy. Compile the optional native predictor on macOS to speed
up the build. Omit the compiler and export lines for the NumPy version.

```sh
set -e
D=build/voice-hybrid
clang++ -isysroot "$(xcrun --show-sdk-path)" -std=c++17 -O3 -ffast-math \
  -dynamiclib -framework Accelerate tools/room/predict.cpp -o build/predict.dylib
export SYNTH_ROOM_LIBRARY="$PWD/build/predict.dylib"
python3 tools/room/build_pool.py corpora/ljspeech/LJSpeech-1.1 "$D" --jobs 8
swift build -c release --product voicebuild
.build/release/voicebuild say "$D" "$D/cmudict.dict" "$D/lts.plist" \
  "You have three appointments this afternoon." -o build/demo.wav --set preset=9
```

The builder checks the corpus audio byte for byte against the original pool
and preserves all sample offsets. It refuses to overwrite an existing dry
pool. An incomplete run leaves dry.pcm.partial, which can be moved aside
before restarting. Rebuild the dry pool whenever source recordings change.
A missing or wrong-length pool leaves preset 9 unavailable. Load-time length
checks cannot detect another corpus of identical length.

## Processing

The builder estimates delayed reflections on each recording separately with
four iterations of single-channel weighted prediction error. It uses a
512-sample periodic Hann window, a 128-sample hop and 16 predictors starting
three hops back. The original cuts, model and join metadata remain shared.

After assembly, RoomReduction uses a 512-sample window with a 96-sample hop,
a five-hop delay, exponential energy history and a 0.76 suppression strength.
It restores the assembled clip's RMS subject to peak headroom and leaves
sample count unchanged. Speed conversion follows. The earlier decayReduction
option stays off by default. These are estimates and can soften parts of the
voice as well as reflections.
