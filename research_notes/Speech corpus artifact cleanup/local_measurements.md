# Local measurements of LJSpeech 1.1 (2026-12-09)

Every 50th utterance (262), using the project's forced alignments.

- Speech RMS (aligned phones): -23.2 dBFS median.
- Inner pauses over 200 ms (324, 50 ms trimmed at each edge): -62.5 dBFS median.
- Signal to pause-noise ratio: 39.3 dB.
- Clipped samples (|x| > 0.999): 0.

Context from the project log (docs/direction.md): the shipped voice no longer
applies PSOLA pitch modification during normal selection (intonation comes
from selecting units); the listener heard every PSOLA-modified version as
having an unstable "envelope" and the unmodified old voice as clearer and
less metallic. PSOLA remains only for fast rates and VoiceOver's lowered
element types. Build 16 adds same-word and phone-two-away context costs;
the listener now calls it stable and a daily driver.
