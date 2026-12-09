#!/bin/zsh
# eval/folds.sh TAG [--set ...]: recognition errors on four disjoint
# held-out folds of 205 utterances each (offsets 8, 24, 32, 48 of every
# 64th LJSpeech line), 820 in all, each synthesized without its own
# recording. Appends "date tag fold errors... total config" to
# eval/folds.tsv. One selection change churns about +-40 errors on one
# fold; four folds halve the noise.
set -e
cd "${0:A:h}/.."
tag=$1; shift
voice=${VOICE:-build/voice-int-mix}
vb=.build/release/voicebuild
row=()
total=0
for off in 8 24 32 48; do
  out=build/folds/$tag-$off
  rm -rf "${out:?}"; mkdir -p "$out"
  $vb evaluate $voice corpora/cmudict/cmudict.dict build/lts.plist corpora/ljspeech/LJSpeech-1.1 build/align/alignments.tsv "$out.eval.tsv" --offset $off --save "$out" "$@" > "$out.log" 2>&1
  build/asr "$out"/*.wav 2>/dev/null > "$out.raw.tsv"
  paste <(cut -f1 "$out.raw.tsv") <(cut -f2 "$out.raw.tsv" | $vb normalize) > "$out.tsv"
  $vb normalize < "$out/refs.txt" > "$out/refs.norm.txt"
  e=$(python3 eval/wer.py "$out/refs.norm.txt" "$out.tsv" | tail -1 | sed -E 's/.*\(([0-9]+)\/.*/\1/')
  row+=($e); total=$((total + e))
done
[[ -f eval/folds.tsv ]] || printf "date\ttag\tf8\tf24\tf32\tf48\ttotal\tconfig\n" > eval/folds.tsv
printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$(date +%F)" "$tag" $row[1] $row[2] $row[3] $row[4] $total "$*" >> eval/folds.tsv
tail -1 eval/folds.tsv
