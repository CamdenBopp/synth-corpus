"""Make an experimental v2 unit table with earlier consonant-to-vowel marks.

Keep original audio, join samples and join features. Use a fresh destination.
"""
import argparse
from pathlib import Path
import struct

# SynthText/Phone.swift declaration order and SynthVoice/VoiceFile.swift v2.
VOWELS = frozenset([0,1,2,3,4,5,10,11,12,16,17,24,25,32,33])
SIL = 39
HEADER = struct.Struct('<IIdQ')
RECORD_SIZE = 92
SAMPLES = struct.Struct('<III')


def modify(data):
    magic, version, rate, count = HEADER.unpack_from(data)
    if (magic, version, rate) != (0x53594E56, 2, 22050) or len(data) != HEADER.size + count*RECORD_SIZE:
        raise ValueError('expected 22050 Hz voice v2')
    changed = 0
    for offset in range(HEADER.size, len(data), RECORD_SIZE):
        left, right = data[offset:offset+2]
        if left in VOWELS or left == SIL or right not in VOWELS:
            continue
        start, end, boundary = SAMPLES.unpack_from(data, offset+8)
        # Leave at least one frame on the left.
        if boundary - start >= 442:
            SAMPLES.pack_into(data, offset+8, start, end, boundary-221)
            changed += 1
    return changed


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    data = bytearray((args.bundle/'units.bin').read_bytes())
    count = modify(data)
    args.output.mkdir()
    for name in ('pool.pcm', 'wordkeys.bin', 'cmudict.dict', 'cmudict-LICENSE',
                 'lts.plist', 'breaks.plist', 'durations.plist', 'intonation.plist'):
        (args.output/name).symlink_to((args.bundle/name).resolve(strict=True))
    (args.output/'units.bin').write_bytes(data)
    print('Shifted', count, 'consonant-to-vowel marks')
