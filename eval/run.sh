#!/bin/zsh
# eval/run.sh <tag> [batch flags...]: synthesize eval/sentences.txt and
# eval/heldout.txt into build/sweep, transcribe with build/asr, print WER.
# Tune on held-out; the test set alone is too small (231 words) to pick weights.
tag=$1; shift
for set in sentences heldout; do
  .build/release/voicebuild batch build/voice-lj corpora/cmudict/cmudict.dict build/lts.plist eval/$set.txt build/sweep/$tag-$set "$@" | grep "pitch vs" | sed "s/^/$tag $set /"
  build/asr build/sweep/$tag-$set/*.wav > build/sweep/$tag-$set.tsv 2>/dev/null
  echo "$tag $set $(python3 eval/wer.py eval/$set.txt build/sweep/$tag-$set.tsv | tail -1)"
done
