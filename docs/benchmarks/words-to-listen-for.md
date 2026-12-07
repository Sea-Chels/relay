# Words to listen for: does Apple's recognizer take a word list?

**Date:** 2026-12-07
**Question:** Plan step 3.1 passes a list of names, places and terms to the speech engine so they're heard
correctly. Does Apple's on-device recognizer use such a list, and what does it cost?

**Outcome:**
- **`SpeechTranscriber` (Relay's recognizer) ignores word lists.** With the list set through
  `AnalysisContext.contextualStrings`, its output was identical, character for character, whether the
  context was set before or after preparing.
- **`DictationTranscriber` uses the list,** but it's the weaker recognizer overall: it drops and mangles
  ordinary words.
- **So Relay runs both on the same audio and merges them.** It keeps `SpeechTranscriber`'s text and takes
  only listed words from dictation (`WordList.merge` in RelayCore). This applies only when a list is set,
  and only in English and Spanish, where it helped.

## What was tested

- **Audio:** sentences full of names, spoken by macOS voices to files (`say -v Samantha` for English,
  `Yuna` for Korean, `Eddy` for Mexican Spanish). Synthetic speech, so it's repeatable, but cleaner than a
  real voice in a room.
- **Recognizers:** `SpeechTranscriber(locale:transcriptionOptions: [], reportingOptions: [],
  attributeOptions: [.transcriptionConfidence])`, as in `LanguageStream`, and
  `DictationTranscriber(locale:contentHints: [.shortForm], …)`, both on one `SpeechAnalyzer` reading the
  file.
- **Machine:** MacBook Pro M3 Pro, macOS 26.5.2. Same Speech framework as iOS 26.
- **Scripts:** `docs/benchmarks/words/`.
  - `speech-with-context.swift`: `SpeechTranscriber` with and without the list.
  - `speech-and-dictation.swift`: both recognizers on one analyzer, with timings.

## Results

### English

The word list: Seoyeon, Haeundae, Thibault, Kubernetes, Jamsil, Lotte, Siobhan, Nguyen, Itaewon,
Joon-ho, Dohyun, Minji, Seongsu.

| Said | SpeechTranscriber (list ignored) | Dictation with the list | Merged (what Relay shows) |
|---|---|---|---|
| I'm meeting Seoyeon at Haeundae beach tomorrow. | I'm meeting ZNI in at Tiundi Beach tomorrow. | I'm meeting ZNIN at Hyde Beach tomorrow | unchanged |
| Please ask Thibault about the Kubernetes rollout. | Please ask T-Bo about the Kubernitz rollout. | Please ask **Thibault** about the Cuban needs roll | Please ask **Thibault** about the Kubernitz rollout. |
| We are staying in Jamsil near the Lotte tower. | We are staying in Jamsil near the latte tower. | We are staying in **Jamsil** near the **Lotte** Tower | …near the **Lotte** tower. |
| Siobhan Nguyen will join us for dinner in Itaewon. | Siobhan Wynn will join us for dinner in a tea win. | Siobhan when will join us for dinner in a tea | unchanged |
| Tell Joon-ho that Dohyun and Minji are at Seongsu station. | Tell Jun Ho that Dahayan and Menji are at Zianzu station. | Tell **Joon-ho** that **Dohyun** and **Minji** are at Zizo station | Tell **Joon-ho** that **Dohyun** and **Minji** are at Zianzu station. |

- Listed names heard correctly: 2 of 13 without the list, 7 of 13 merged.
- The merge keeps the main recognizer's words everywhere else. It doesn't take "Cuban needs roll" or
  "when will join".

### Korean

The word list: 해운대, 서연, 도현, 민지, 성수역, 잠실, 롯데타워, 준호, 쿠버네티스.

- `SpeechTranscriber` was already nearly perfect. Its one miss was 서연, heard as 소연.
- Dictation with the list was worse: 서현, 동현, and 친구 ("friend") in place of 준호.
- It was also 450–800 ms slower per sentence.
- So Korean doesn't use dictation.

### Spanish

The word list: Thibault, Coyoacán, Siobhan, Kubernetes, Xochimilco, Joon-ho, Dohyun, Tlaquepaque, Nguyen.

- The synthetic voice was poor enough that the main recognizer mangled whole sentences ("Man and of a
  thybald and po").
- Dictation still picked up Thibault and Tlaquepaque from the list.
- Weak evidence, but positive, so Spanish uses dictation. Retest with a real speaker.

### Chinese

Not tested. Its transcripts have no spaces to line words up by, so the merge can't work as written.

### Speed

- Adding dictation to the analyzer cost 0–370 ms per English sentence on the Mac, because finalizing waits
  for both recognizers.
- Only phones with a word list pay this, and only for English and Spanish.
- The phone cost still needs measuring.

## Tradeoffs and caveats

- **A word that sounds like a listed one becomes it.** With "Lotte" listed, someone saying "latte" may get
  "Lotte". That's the point of a list, but keep it to words that get misheard.
- **Extra download:** dictation needs its own model, about the size of a speech model. It's fetched the
  first time a list is saved (`ReadinessModel.prepareWordList`). Without it, listening carries on
  without the list.
- **Battery:** a second model runs on the same audio while listening.
- **Test conditions:** synthetic voices on a Mac. Real speech in a room will differ. The phone check is
  part of phase 3's hand tests.

## Reproducing it

1. Make clips: `say -v Samantha -o 1.aiff "Please ask Thibault about the Kubernetes rollout."`
   (`< /dev/null` inside loops).
2. Compile: `swiftc -O -o both speech-and-dictation.swift`.
3. Run `./both en-US - *.aiff` for the main recognizer alone, then
   `./both en-US "Thibault,Kubernetes" *.aiff` for both. Each line prints the speech text, the dictation
   text and the time.
4. `speech-with-context.swift` shows that `SpeechTranscriber` alone gives the same text with and without
   a list.
