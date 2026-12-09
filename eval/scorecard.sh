#!/bin/zsh
# eval/scorecard.sh TAG [--set ...]: render, transcribe and score one version,
# then append its row to eval/history.tsv.
#   Big set: the 205 utterances held out of the voice (every 64th LJ line),
#     scored against their real recordings.
#   Small set: eval/{sentences,heldout,questions,written}.txt.
# Set NOTE="..." to annotate the row. VOICE overrides build/voice-int-mix.
set -e
cd "${0:A:h}/.."
tag=$1; shift
voice=${VOICE:-build/voice-int-mix}
dict=corpora/cmudict/cmudict.dict; lts=build/lts.plist
vb=.build/release/voicebuild

out=build/big/$tag; rm -rf $out; mkdir -p $out
$vb evaluate $voice $dict $lts corpora/ljspeech/LJSpeech-1.1 build/align/alignments.tsv build/eval/big-$tag.tsv --save $out "$@" > $out.log 2>&1
build/asr $out/*.wav 2>/dev/null > $out.raw.tsv
paste <(cut -f1 $out.raw.tsv) <(cut -f2 $out.raw.tsv | $vb normalize) > $out.tsv
# References go through the same normalizer as the transcripts, so "Mr."
# against "mister" or "etc." against "et cetera" is not counted as an error.
$vb normalize < $out/refs.txt > $out/refs.norm.txt
python3 eval/wer.py $out/refs.norm.txt $out.tsv > $out.wer

for set in sentences heldout questions written ui; do
  o=build/sweep/$tag-$set
  $vb batch $voice $dict $lts eval/$set.txt $o "$@" > $o.log 2>&1
  build/asr $o/*.wav 2>/dev/null > $o.raw.tsv
  if [[ $set == written || $set == ui ]]; then
    paste <(cut -f1 $o.raw.tsv) <(cut -f2 $o.raw.tsv | $vb normalize) > $o.tsv
  else cp $o.raw.tsv $o.tsv; fi
done

# Intonation-only sets: rendered, not transcribed.
for set in yesno wh; do
  $vb batch $voice $dict $lts eval/$set.txt build/sweep/$tag-$set "$@" > build/sweep/$tag-$set.log 2>&1
done

python3 -I eval/scorecard.py $tag --config "$*" --note "${NOTE:-}"
