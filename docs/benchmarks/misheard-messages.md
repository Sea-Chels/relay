# Flagging misheard messages: where to put the cut-off

**Date:** 2026-12-07
**Question:** Plan step 3.3 marks a message "may be misheard" when Apple's recognizer is unsure of it.
Which confidence measure predicts a misheard message, and at what cut-off?

**Outcome:** flag a message when the recognizer's mean per-word confidence is below **0.85**
(`Misheard.cutoff` in RelayCore).
- On 260 test clips it flagged 58. Of those, 51 really were misheard (88%).
- It caught 64% of all misheard clips.
- It never flagged a clean clip that was heard correctly.

## What was tested

- **Recognizer:** `SpeechTranscriber` with `.transcriptionConfidence`, the same settings as
  `LanguageStream`. Confidence is the character-weighted mean over the text's runs, as Relay computes it.
- **Clips:**
  - English: 35 sentences (30 everyday ones plus 5 full of names), spoken by `say -v Samantha`.
  - Korean: 30 sentences (Apple Translation's Korean for the everyday English ones), spoken by `say -v Yuna`.
  - Each clip was run clean, then with white noise mixed in at 10, 5 and 0 dB signal-to-noise. That gives
    260 clips.
- **Misheard** means over 15% errors against the script: word errors for English, character errors for
  Korean (punctuation and case ignored). By that measure 80 of the 260 were misheard.
- **Machine:** MacBook Pro M3 Pro, macOS 26.5.2.

## Results

Precision is how many flagged clips were really misheard. Recall is how many misheard clips got flagged.

| Rule | Flagged | Really misheard | Precision | Recall |
|---|---|---|---|---|
| mean < 0.80 | 45 | 42 | 0.93 | 0.53 |
| **mean < 0.85** | **58** | **51** | **0.88** | **0.64** |
| mean < 0.88 | 85 | 67 | 0.79 | 0.84 |
| lowest word < 0.50 | 53 | 41 | 0.77 | 0.51 |
| lowest word < 0.70 | 94 | 66 | 0.70 | 0.82 |
| mean < 0.85 or lowest word < 0.35 | 62 | 54 | 0.87 | 0.68 |

- **The mean beats the lowest word.** The lowest word's confidence is often low on correct sentences.
- **Adding a lowest-word rule** to the mean caught 3 more misheard clips, at the cost of one false flag on
  clean speech. Not worth a second rule.
- **Why 0.85 and not 0.88:** 0.88 catches more but flags 18 correct messages instead of 7. A marker that
  is usually wrong gets ignored, so precision was weighted over recall.

By language and noise, at 0.85:

| | Clean | 10 dB | 5 dB | 0 dB |
|---|---|---|---|---|
| English: misheard / flagged right / false flags | 8 / 5 / 0 | 11 / 6 / 0 | 13 / 7 / 1 | 20 / 17 / 2 |
| Korean: misheard / flagged right / false flags | 1 / 0 / 0 | 5 / 0 / 0 | 5 / 1 / 3 | 17 / 15 / 1 |

### What it misses

Mostly confident mistakes, which no confidence rule can catch:
- **Names heard as ordinary words:** "Siobhan Wynn will join us for dinner in a tea win" scored a mean
  of 0.86. Step 3.1's word list is the fix for names.
- **A wrong word that makes sense:** 오늘 좋아하셔서 정말 고마워 for 도와줘서 scored a mean of 0.94.

## Tradeoffs and caveats

- **Synthetic voices and white noise** aren't real people in a café. The cut-off should be checked
  against real conversation; the Cohere prototype's conversation set (`docs/cohere-prototype.md`, step
  5) can do that.
- **Only the phone that heard a message flags it.** Confidence isn't sent to linked phones, so they
  show no marker. Only that phone may correct the message anyway, and its correction reaches the others.
- **No confidence, no flag.** The language detector's fallback (Whisper) reports none, and a corrected
  message clears it.

## Reproducing it

From `docs/benchmarks/misheard/`:

1. Make the clips: `say -v Samantha -o audio/enN.aiff "…"` for each line of `sentences.en.txt`, and
   `say -v Yuna` for `sentences.ko.txt` (`< /dev/null` inside loops).
2. Run `swiftc -O -o confidence confidence.swift`, then
   `./confidence en-US clean $(for i in $(seq 1 35); do echo audio/en$i.aiff; done) > results/en.clean.out`.
   The clips must be in sentence order, which a plain `audio/en*.aiff` isn't. Use `10`, `5` and `0` in place of `clean` to mix noise in at that SNR in dB.
   Do the same for Korean with `ko-KR`.
3. `python3 score.py` prints the tables above; `python3 score.py all` lists every clip.
