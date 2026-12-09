#!/bin/zsh
# eval/written.sh <tag> [voicebuild binary]: synthesize eval/written.txt
# (dates, times, phone numbers, addresses, homographs), transcribe it, and
# score against eval/written-spoken.txt. The transcripts go through
# `voicebuild normalize` first, because the recognizer writes "3:30 PM".
tag=$1; bin=${2:-.build/release/voicebuild}
out=build/sweep/$tag-written
$bin batch build/voice-lj corpora/cmudict/cmudict.dict build/lts.plist eval/written.txt $out > /dev/null
build/asr $out/*.wav 2>/dev/null > $out.raw.tsv
paste <(cut -f1 $out.raw.tsv) <(cut -f2 $out.raw.tsv | .build/release/voicebuild normalize) > $out.tsv
python3 eval/wer.py eval/written-spoken.txt $out.tsv
