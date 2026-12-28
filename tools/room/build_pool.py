"""Build the optional preset 9 PCM pool from a matching LJSpeech bundle."""
import os
os.environ["VECLIB_MAXIMUM_THREADS"] = "1"
os.environ["OPENBLAS_NUM_THREADS"] = "1"
import argparse
import ctypes
import functools
import concurrent.futures
from pathlib import Path
import time

import numpy as np
from scipy import signal
from scipy.io import wavfile


@functools.cache
def accelerator():
    # Optional compiled version of the same predictor. Loaded per worker.
    library = os.environ.get("SYNTH_ROOM_LIBRARY")
    if not library:
        return None
    fn = ctypes.CDLL(library).predict
    fn.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    fn.restype = None
    return fn


def dereverberate(samples):
    """Single-channel weighted prediction error, fit per source recording."""
    options = dict(fs=22050, window="hann", nperseg=512, noverlap=384)
    spectrum = signal.stft(samples, **options)[2].copy(order="C")
    native = accelerator()
    if native and spectrum.dtype == np.complex64:
        native(spectrum.ctypes.data, *spectrum.shape)
        return signal.istft(spectrum, **options)[1][:len(samples)]
    result = np.empty_like(spectrum)
    diag = np.arange(16)
    smooth = np.array([[0.2, 0.6, 0.2]], dtype=samples.dtype)
    # Work in small groups of bins to keep the predictor in cache.
    for k in range(0, len(spectrum), 8):
        y = spectrum[k:k+8]
        direct = y
        # 16 predictors, from 18 hops back through 3 hops back.
        padded = np.pad(y, ((0, 0), (18, 0)))
        x = np.lib.stride_tricks.sliding_window_view(padded, 19, axis=1)[:, :, :16].copy()
        for _ in range(4):
            power = signal.convolve2d(abs(direct)**2, smooth, mode="same")
            floor = 1e-4 * power.max(axis=1, keepdims=True) + 1e-14
            weights = 1 / np.maximum(power, floor)
            adjoint = (x.conj() * weights[:, :, None]).transpose(0, 2, 1)
            covariance = adjoint @ x
            trace = covariance.trace(axis1=1, axis2=2).real
            covariance[:, diag, diag] += (0.004 * trace / 16 + 1e-7)[:, None]
            coefficients = np.linalg.solve(covariance, adjoint @ y[:, :, None])
            direct = y - (x @ coefficients)[:, :, 0]
        result[k:k+8] = direct
    return signal.istft(result, **options)[1][:len(samples)]


def process(path):
    rate, x = wavfile.read(path)
    if rate != 22050 or x.ndim != 1 or x.dtype != np.int16 or len(x) < 512:
        raise ValueError(f"Expected mono 22.05 kHz PCM16: {path}")
    y = dereverberate(x.astype(np.float32) / 32768)
    if y.shape != x.shape or not np.isfinite(y).all():
        raise ValueError(f"Invalid result for {path}")
    pcm = np.rint(y * 32768)
    clipped = np.count_nonzero((pcm < -32768) | (pcm > 32767))
    return x.tobytes(), np.clip(pcm, -32768, 32767).astype("<i2").tobytes(), clipped


def build(corpus, voice, jobs):
    ids = [row.split("|")[0] for row in (corpus / "metadata.csv").read_text().splitlines()]
    final = voice / "dry.pcm"
    temp = voice / "dry.pcm.partial"
    if final.exists():
        raise FileExistsError(final)
    start = time.monotonic()
    clipped = 0
    with (voice / "pool.pcm").open("rb") as original, temp.open("xb") as output:
        with concurrent.futures.ProcessPoolExecutor(max_workers=jobs) as pool:
            # Bound in-flight data, and keep each clip's offsets unchanged.
            for offset in range(0, len(ids), 128):
                paths = [corpus / "wavs" / (uid + ".wav") for uid in ids[offset:offset+128]]
                for path, (raw, dry, count) in zip(paths, pool.map(process, paths)):
                    if original.read(len(raw)) != raw:
                        raise ValueError(f"Pool and corpus differ at {path}")
                    output.write(dry)
                    clipped += count
                print(offset+len(paths), len(ids), round(time.monotonic()-start, 1), clipped, flush=True)
        if original.read(1) or output.tell() != original.tell():
            raise ValueError("Pool lengths differ")
    temp.rename(final)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path)
    parser.add_argument("voice", type=Path)
    parser.add_argument("--jobs", type=int, default=8)
    args = parser.parse_args()
    build(args.corpus, args.voice, args.jobs)
