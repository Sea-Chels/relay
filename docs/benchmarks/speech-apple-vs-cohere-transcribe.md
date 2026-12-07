# Speech recognition benchmark: Apple SpeechTranscriber vs Cohere Transcribe 2 Nano

**Date:** 2026-12-07
**Question:** Should Relay replace Apple's on-device speech recognizer (`SpeechAnalyzer` +
`SpeechTranscriber`, used by `LanguageStream`) with Cohere Transcribe 2 Nano? Speed and accuracy are the
top priorities.

**Outcome: Cohere Nano is clearly more accurate, and at least as fast on a Mac.**
- English: about half the errors (4.5% vs 8.9% word error rate).
- Korean: about a quarter fewer errors (2.6% vs 3.4% character error rate).
- A 4-bit build keeps that accuracy at 350 MB.

It isn't a drop-in swap, though:
- There's no official iPhone runtime, so it needs porting and a phone measurement first.
- It doesn't report confidence, which Relay's language picking and plan step 3.3 use.
- It takes no custom vocabulary (step 3.1).

Worth a phone prototype before any decision; not a switch yet.

## Background

- Relay transcribes with Apple's recognizer: one `SpeechTranscriber` per seated language, fed live audio
  while someone talks. `LanguageResolver` then picks the real language using recognizer confidence, a
  Whisper Tiny vote on the sound, a text classifier and the script.
- Whisper only votes on the language; it doesn't write the transcript.
- Cohere released Transcribe 2 and Transcribe 2 Nano on 2026-12-07 as open weights (Apache 2.0). Nano
  (0.45B parameters) is the size aimed at on-device use.

## What was tested

| | Apple | Cohere Transcribe 2 Nano |
|---|---|---|
| Model | Apple's on-device speech models for `en_US` and `ko_KR` (downloaded through `AssetInventory`, as Relay does) | [CohereLabs/cohere-transcribe-2.0-nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano), revision `5c711e69110b7a9759876fe2e1ad4d831ab7bdc8`, BF16; plus a 4-bit build made with `mlx_audio.convert -q --q-bits 4` (350 MB) |
| Setup | `SpeechTranscriber(locale:, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.transcriptionConfidence])`: the same as `LanguageStream.transcriber(for:)`. A fresh analyzer per clip, prepared with `bestAvailableAudioFormat`, then `start(inputAudioFile:finishAfterFile: true)` | mlx-audio 0.6.10 (MLX 0.32.5, Python 3.12.16) on the GPU. The model is loaded once and warmed up on one clip; `generate(path, language=…, transcript_mode="clean")`, greedy decoding |
| Language | `en-US` / `ko-KR`, the locales `LanguageID` uses | Three runs: language passed (`en`/`ko`); automatic language detection (`auto`); and the 4-bit build with the language passed |
| Timing | Transcription only (analyzer setup, a median 45 ms, timed separately and excluded) | Transcription only (model load excluded) |

**Test data:** [FLEURS](https://huggingface.co/datasets/google/fleurs) (Google; ungated), `test` split.
- It's read speech by native speakers, with human reference transcripts, recorded at 16 kHz.
- We used the first 100 rows of `data/ko_kr/test.tsv` and `data/en_us/test.tsv`, with their audio from
  `audio/test.tar.gz`.
- Korean: 20.9 minutes, clips 4.7–24.1 s (median 12.5 s). English: 15.9 minutes, clips 4.4–20.4 s
  (median 9.2 s).
- FLEURS sentences are the same Wikipedia sentences as the FLORES translation test, read aloud.

**Machine:** MacBook Pro, Apple M3 Pro (18-core GPU), 18 GB, macOS 26.5.2, Swift 6.3.3.

## How it was scored

- **English: word error rate (WER).** Substituted, inserted and deleted words, divided by the
  reference's word count.
- **Korean: character error rate (CER), spaces removed.** The usual measure for Korean, whose word
  spacing varies between correct writers.
- **Normalization, the same for every system and the references:** Unicode NFKC, lowercase, all
  punctuation turned into spaces, whitespace collapsed. The references are FLEURS's raw transcription
  column, normalized this way.
- Numbers aren't converted ("2" vs "two" counts as an error), which costs both systems.
- **Speed:** milliseconds per clip, and the real-time factor (processing time ÷ audio length; lower is
  faster).

## Results

### Accuracy, all 100 clips per language (lower is better)

| System | English WER | Korean CER |
|---|---|---|
| Apple | 8.87% | 3.38% |
| **Cohere Nano, language given** | **4.50%** | **2.59%** |
| Cohere Nano, auto-detect | 4.50% | 2.80% |
| Cohere Nano 4-bit, language given | 4.68% | 2.63% |

- Clip by clip (Cohere with the language given vs Apple): Cohere had fewer errors on 53 English clips
  and Apple on 4. In Korean, Cohere had fewer on 27 and Apple on 6. The rest tied.
- Apple's English errors are mostly names and less common words. Examples from the test:
  - "Argentine First Lady Cristina Fernandez de Kirchner" became "Argentina versus Lady Christina
    Fernandez and Kirschner"
  - "Congolese Francs" became "it can go these francs"
  - "cactus finch, Geospiza conirostris" became "cactus bench, just visa, cornirostres"
- Cohere got all three right, or nearly.
- Apple's Korean showed occasional sound-alike substitutions ("실험용" experimental became "실업용",
  "에볼라" Ebola became "애벌레" larva). In 2 of 100 clips it also ended the sentence twice
  ("…입증되 않았다. 않았습니다."). Cohere had neither.
- Auto-detect costs Cohere nothing in English and a little in Korean (2.59% to 2.80%).

### The shortest clips

Cohere warns that automatic language detection gets worse on clips under 4 s, so the 25 shortest clips
per language were scored separately:

| System | English, 4.4–7.0 s (WER) | Korean, 4.7–9.9 s (CER) |
|---|---|---|
| Apple | 8.33% | 3.06% |
| Cohere Nano, language given | 2.86% | 1.84% |
| Cohere Nano, auto-detect | 2.86% | 1.96% |
| Cohere Nano 4-bit, language given | 3.10% | 1.84% |

FLEURS has no clips under 4.4 s, so this **doesn't test the under-4-second case** that matters for
short conversational turns ("Yes", "How much?").

### Speed on the Mac (milliseconds per clip)

| System | English median | English p90 | English RTF | Korean median | Korean p90 | Korean RTF |
|---|---|---|---|---|---|---|
| Apple | 242 | 424 | 0.028 | 139 | 188 | 0.011 |
| Cohere Nano, language given | 112 | 175 | 0.013 | 142 | 190 | 0.012 |
| Cohere Nano, auto-detect | 106 | 152 | 0.012 | 141 | 188 | 0.012 |
| Cohere Nano 4-bit, language given | 80 | 110 | 0.009 | 103 | 135 | 0.008 |

- All of these are far faster than real time: a 10-second clip takes 0.1–0.3 s.
- In the app, Apple's analyzers hear audio while the person is still talking, so less work is left
  when they stop. Cohere only starts once the utterance has ended, so its whole processing time is
  added after speech ends. These whole-file numbers therefore flatter Cohere slightly relative to
  Relay's real pipeline.

### Size and memory

| | Apple | Cohere Nano BF16 | Cohere Nano 4-bit |
|---|---|---|---|
| Download | System assets per language, managed by iOS | ~0.9 GB | 350 MB |
| Peak memory (MLX) | Managed by the system | 1.04–1.06 GB | 0.47–0.50 GB |
| Model load | Per analyzer, a median 45 ms | ~1 s (warm) | ~0.14 s (warm) |

### Speed on the phone

**Not measured.** This is an estimate:
- The iPhone 16 Pro's GPU has 6 cores to the M3 Pro's 18, so expect roughly 3× slower.
- That puts the 4-bit build at about 250–400 ms for a 10-second utterance after the speaker stops, and
  less for short turns.
- Apple's recognizer runs on the Neural Engine and is already fast in Relay (results arrive within a
  few hundred milliseconds of speech ending).

## Tradeoffs of switching to Cohere Transcribe 2 Nano

| | Apple SpeechTranscriber | Cohere Nano (4-bit) |
|---|---|---|
| Accuracy (this test) | English 8.9% WER, Korean 3.4% CER | English 4.7% WER, Korean 2.6% CER |
| Speed on the phone | Measured: fast; streams while you talk | Estimated ~0.25–0.4 s per 10 s after speech ends; unmeasured |
| iPhone runtime | Built in (Neural Engine) | None official. MLX (`mlx-swift`) or a Core ML conversion would have to be built and verified; mlx-audio is Python-only here |
| Size | System assets | +350 MB download, ~0.5 GB memory while running |
| Confidence scores | Yes (`transcriptionConfidence`), used by `LanguageResolver` | Not exposed by this port. The resolver's main signal and step 3.3's "may be misheard" flag would need another source |
| Language handling | One recognizer per seated language, then the resolver picks | One pass with auto-detect could replace two recognizers plus the resolver. This port returns no language label, but Hangul vs Latin script tells Korean from English |
| Mixed Korean and English in one sentence | Not tested | Cohere's model card says Nano makes about twice the full model's errors on code-switched speech |
| Custom vocabulary (step 3.1) | Contextual strings supported | Not supported |
| Short turns under 4 s | Not tested | Documented weak spot for auto-detect; not testable with FLEURS |
| Privacy | On-device | On-device (open weights, no account or network) |
| License | System framework | Apache 2.0 |

## Caveats

- FLEURS is clean read speech, not two people talking in a room. Background noise, distance, accents
  and fast casual speech may change the gap either way.
- Nothing under 4.4 s was tested, though many conversational turns are shorter.
- Apple's numbers come from whole-file transcription on a Mac. In Relay it's fed live audio, which is
  faster at the moment speech ends, and its accuracy should be the same.
- No phone measurements for Cohere; the phone figures above are estimates.
- 100 clips per language. The English gap (4.4 points, 53 to 4 clips) is large enough to trust; the
  Korean gap (0.8 points, 27 to 6 clips) is smaller but consistent.

## What this means for the plan

- Cohere Transcribe 2 Nano is the first candidate that clearly beats Apple's recognizer on accuracy,
  especially in English and on names. It deserves a phone prototype before anything is decided.
  Suggested Phase 3 step:
  1. Run the 4-bit build on the iPhone through MLX Swift or Core ML.
  2. Measure latency after speech ends, memory, battery and heat.
  3. Test short turns and mixed Korean–English speech with recordings of real conversation.
  4. Work out a substitute for Apple's confidence scores before replacing anything.
- Until then, Apple's recognizer stays: it's built in, measured fast on the phone, and the language
  resolver, custom vocabulary (3.1) and the confidence flag (3.3) depend on it.

## Reproducing it

The scripts are in `docs/benchmarks/speech/`:

| File | What it does |
|---|---|
| `apple-asr.swift` | Transcribes each file in a list with Relay's `SpeechTranscriber` setup, installing speech assets if needed; writes transcripts and per-clip setup ms, transcribe ms and audio seconds |
| `cohere.py` | Loads a Cohere model once with mlx-audio, warms it up, then transcribes each file with a given language or `auto`; writes transcripts, per-clip ms and audio seconds, and reports peak memory |
| `score.py` | WER (English) and CER (Korean) with the shared normalization, speed statistics, and the 25-shortest-clips breakdown |

Steps, from a scratch folder, with Python 3.12 (`brew install python@3.12`) and a venv:

1. `pip install huggingface_hub mlx-audio soundfile`.
2. Download from the `google/fleurs` dataset repo:
   - `data/{ko_kr,en_us}/test.tsv` and `data/{ko_kr,en_us}/audio/test.tar.gz`.
   - Take the first 100 rows of each TSV into `clips/<lang>/set.tsv`, and extract those rows' WAV files
     (column 2) into `clips/<lang>/test/`.
   - Write their absolute paths to `clips/<lang>/paths.txt`.
3. Apple: `swiftc -O -o apple-asr apple-asr.swift`, then
   `./apple-asr en-US clips/en_us/paths.txt apple.en.txt` and
   `./apple-asr ko-KR clips/ko_kr/paths.txt apple.ko.txt`.
4. Cohere:
   - `python cohere.py CohereLabs/cohere-transcribe-2.0-nano en clips/en_us/paths.txt cohere.en.txt`,
     then the same with `ko` and with `auto` (outputs `cohere-auto.<lang>.txt`).
   - For the 4-bit build: `python -m mlx_audio.convert --hf-path CohereLabs/cohere-transcribe-2.0-nano
     --mlx-path ./nano-4bit -q --q-bits 4`, then run `cohere.py ./nano-4bit …` into `cohere4.<lang>.txt`.
5. `python score.py`.
