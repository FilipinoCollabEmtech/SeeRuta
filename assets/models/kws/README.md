# Wake word model ("SeeRuta")

Keyword-spotting model used by `lib/services/wake_word_service.dart` with
sherpa-onnx (on-device, no network).

- Source: https://github.com/k2-fsa/sherpa-onnx/releases/tag/kws-models
- Archive: `sherpa-onnx-kws-zipformer-zh-en-3M-2025-12-20.tar.bz2`
- Model: streaming zipformer transducer, 3M parameters, Chinese + English,
  `chunk-16` export (320 ms decision latency), int8 encoder/joiner.
- License: Apache 2.0.

Only the files the app loads are copied here (5.5 MB): the int8 encoder and
joiner, the float decoder, `tokens.txt`, and `keywords.txt`. `en.phone`
(3.3 MB) is only needed by the `text2token` tool to turn English words into
phonemes; the app ships the generated keyword line instead.

## Keywords

`keywords.txt` holds one keyword per line as phoneme tokens, with `@` and the
display name at the end:

```
S IY1 R UW1 T AH0 @SeeRuta      # see-roo-ta
```

A line may end with `:score` (keyword boost, default 1.0) and `#threshold`
(acoustic probability, default 0.25), e.g.
`S IY1 R UW1 T AH0 @SeeRuta :2.0 #0.2`. These are per-keyword overrides of
`keywordsScore`/`keywordsThreshold`; the app sets neither, so the tuned value
below applies.

## Noisy-area tuning (2026-11-26)

Measured offline with the same five assets and sherpa-onnx 2.0.3 on Linux:
10 synthesised positives (espeak-ng, 8 voices, 145–185 wpm), 9 near-miss
phrases ("see the root", "see rota", "sea ruta", "c ruta", "see rutabaga",
"seat ruta", ...), 8 ordinary sentences ("see the route", "how far is the
route", "navigate to colon street", "where is the nearest terminal", two
Bisaya lines, ...), each mixed with pink or babble noise at 20/10/5/0 dB SNR,
plus 8 noise-only clips of 20 s. That is 183 clips per setting; the
near-miss column counts wakes on the 93 negative clips (near-misses and
sentences in every condition, plus the noise-only clips).

Only one setting was worth changing: **`maxActivePaths`**. Detections out of
10, with pink and babble noise at each SNR:

| setting | clean | pink 20/10/5/0 dB | babble 20/10/5/0 dB | near-miss wakes |
| --- | --- | --- | --- | --- |
| defaults (4 active paths) | 8 | 5 / 4 / 3 / 3 | 7 / 7 / 4 / 1 | 7 files, 2 phrases |
| **`maxActivePaths: 8`** | **10** | **10 / 7 / 5 / 7** | **8 / 8 / 5 / 2** | 9 files, 3 phrases |
| 8 paths + `keywordsScore: 1.5` | 10 | 9 / 7 / 6 / 6 | 8 / 7 / 5 / 1 | 16 files, 5 phrases |
| 8 paths + `keywordsScore: 2.0` | 10 | 8 / 7 / 7 / 4 | 6 / 5 / 5 / 1 | 13 files, 4 phrases |
| 8 paths + `keywordsThreshold: 0.22` | 10 | 8 / 7 / 7 / 5 | 7 / 5 / 5 / 2 | 17 files, 5 phrases |
| 8 paths + `keywordsScore: 3.0` | 6 | 6 / 6 / 4 / 2 | 6 / 4 / 2 / 0 | 8 files, 4 phrases |
| 6 active paths | 10 | 7 / 5 / 5 / 4 | 6 / 5 / 5 / 1 | 8 files, 4 phrases |
| 12 active paths | 10 | 8 / 7 / 7 / 4 | 6 / 5 / 5 / 2 | 16 files, 5 phrases |

`numTrailingBlanks` 2 vs the default 1 made no difference at all. Raising the
keyword boost or loosening the threshold buys a little 5 dB recall but starts
waking on "see the root" and "seat ruta" said in a quiet room, and a score of
3 drops clean detections to 6/10. Eight active paths was the only change that
improved every noise condition: no ordinary sentence ("how far is the route",
"navigate to colon street", "where is the nearest terminal", "maayong buntag",
"salamat kaayo") and no noise-only clip ever fired in any setting. Its extra
near-miss wake was "sea ruta" — the wake word, spelled differently.

The cost is decoding twice as many hypotheses the whole time the wake word is
armed; the model is 3.3M parameters, so this stays small next to the recorder
and the map. On a 2-core laptop the sweep ran at roughly real time per stream.

Caveat: the clips are synthetic, so treat the numbers as relative, not as an
estimate for a particular phone or voice. If real use still misses the word
in a jeepney or market, the next step is a bigger KWS model, not a lower
threshold — a threshold low enough to hear 0 dB babble also hears "c ruta"
in quiet rooms.

## Quiet microphones: input level (2026-11-27)

On the phone the word was missed even in a quiet room. The spotter turned out
not to be level-invariant: the same clips, simply scaled down to simulate a
quiet mic (phone on a table, speaker across the room, or the platform speech
source turning its own gain down), lose detections fast. Same 30 positive and
27 negative clips per row, shipped spotter config, detections out of 10 per
condition (clean / pink 10 dB / babble 10 dB):

| input peak | no leveler | with leveler |
| --- | --- | --- |
| −1 dBFS | 10 / 8 / 9 | 10 / 7 / 9 |
| −21 dBFS | 8 / 4 / 7 | 10 / 6 / 9 |
| −31 dBFS | 3 / 0 / 4 | 10 / 7 / 10 |
| −41 dBFS | 0 / 0 / 1 | 9 / 6 / 9 |

False wakes stayed at **0/27** negative clips (near-miss phrases and unrelated
sentences, clean and at 10 dB) and **0/14** noise-only clips in every row,
including the 32× boosted quiet room.

`InputLeveler` in `lib/services/wake_word_audio.dart` is the fix: 20 ms
blocks, an exponential RMS level, gain toward 0.05 RMS (the level the bundled
clips measure, 0.04–0.07) capped at 32× (+30 dB), the gain change smoothed so
words do not pump, a −70 dBFS gate below which the current gain is held (so
digital silence is not lifted), and a hard clamp to [−1, 1]. Gain never drops
below 1, because loud audio is already fine; the leveler only turns things
up. A 16× cap was measured too: only 6/10 clean at −41 dBFS, versus 9/10 with
32×.

Extra pronunciations of the keyword (`S IH1 R UW1 T AH0`, `S IY1 R UW1 T AA1`,
the flapped `S IY1 R UW1 D AH0`) were measured as additional lines at the
neutral score: **exactly the same** 10/8/9 and 0/54 false wakes, so
`keywords.txt` still has one line.

This model was chosen over the English-only GigaSpeech KWS model because its
English keywords are phonemes, which handles an invented word precisely; the
BPE-based English model did not detect "SeeRuta" in testing with natural
synthesised speech, while this one detects it and ignores unrelated speech.
