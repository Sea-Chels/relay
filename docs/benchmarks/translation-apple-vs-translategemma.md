# Translation benchmark: Apple Translation vs TranslateGemma 4B

**Date:** 2026-12-07
**Question:** Should Relay replace Apple's on-device translator (the `Translation` framework, used by
`AppleTranslator`) with Google's TranslateGemma 4B? Speed and accuracy are the top priorities.

**Outcome: no.** On Korean ↔ English, TranslateGemma 4B ties Apple on meaning and is behind on wording.
On the phone it would be slower and far larger. Apple Translation stays.

## Background

- TranslateGemma 4B (Google, January 2026) is a translation model built on Gemma 3, covering 55
  languages. It was named in the original project brief as an "accuracy path": Apple's translation would
  show first as a draft, then Gemma would replace it with a refined one.
- The brief had run it on a Raspberry Pi 5 at about 4–8 tokens per second, several seconds per sentence.
- The question was whether it beats Apple by enough to justify the cost.

## What was tested

| | Apple Translation | TranslateGemma 4B |
|---|---|---|
| Model | Apple's on-device translation models (Korean and English packs installed) | `translategemma-4b-it-Q4_K_M.gguf` from [42ailab/TranslateGemma-4B-GGUF](https://huggingface.co/42ailab/TranslateGemma-4B-GGUF): 4-bit, 2.49 GB, the build planned for the phone |
| Model SHA-256 | (system component) | `7f7357c14abd9da4eb200b38b05da502cd6e10d7e1d403fbc9f78c19f3209b72` |
| How it ran | `TranslationSession(installedSource:target:)`, the same API Relay uses (`Relay/Services/Translator.swift`) | llama.cpp `llama-server` 1.1.1 (build 12977), all layers on the GPU, 4096-token context |
| Prompt | n/a | Google's official chat template, read out of the GGUF file (`tokenizer.chat_template`) and rendered with Jinja: "You are a professional Korean (ko) to English (en) translator…" |
| Decoding | n/a | Greedy (temperature 0), up to 400 tokens, no prompt cache |

**Test data:** [FLORES-200](https://github.com/facebookresearch/flores), the standard multilingual
translation benchmark, downloaded from Meta (`https://dl.fbaipublicfiles.com/nllb/flores200_dataset.tar.gz`).
- It's professionally translated, aligned sentences in each language.
- We used the first 200 sentences of the `devtest` split: `kor_Hang.devtest` and `eng_Latn.devtest`.
- Both directions were run: Korean → English and English → Korean.
- FLORES+ (the newer copy on Hugging Face) needs a login, so the original public release was used.

**Machine:** MacBook Pro, Apple M3 Pro, 18 GB, macOS 26.5.2, Swift 6.3.3. Both systems ran on the
same Mac, one sentence at a time.

## How it was scored

- **COMET** (`Unbabel/wmt22-comet-da`, unbabel-comet 2.2.7, torch 2.15.0, Python 3.12). It's a learned
  score that compares meaning against the source and the reference, and it tracks human judgment best.
  This is the headline number. It's shown ×100.
- **chrF++** (sacreBLEU 2.6.0). Character n-gram overlap with the reference; fair to Korean, which has
  no clear word boundaries.
- **spBLEU** (sacreBLEU 2.6.0, `flores200` SentencePiece tokenizer). BLEU on subword pieces, the usual
  FLORES variant.
- **Speed:** wall-clock time per sentence, including the full request.

chrF++ and spBLEU reward matching the reference's wording, so they can underrate a model that
paraphrases correctly. COMET is the tie-breaker for meaning.

## Results

### Accuracy (higher is better)

| Direction | System | COMET | chrF++ | spBLEU |
|---|---|---|---|---|
| Korean → English | **Apple** | **88.4** | **56.6** | **33.8** |
| Korean → English | Gemma | 87.7 | 53.1 | 27.9 |
| English → Korean | **Apple** | **89.8** | **36.2** | **28.3** |
| English → Korean | Gemma | 89.6 | 31.0 | 22.9 |

- Sentence by sentence, Gemma's COMET was higher on 74 of 200 (Korean → English) and 81 of 200
  (English → Korean).
- COMET gaps of 0.2–0.7 points are too small to separate the systems on 200 sentences: call it a tie on
  meaning. Apple is clearly ahead on chrF++ and spBLEU, by 3.5–6 points.
- Neither is flawless. In sentence 2 (English → Korean), Apple rendered "Halifax" as "해밀턴" (Hamilton),
  where Gemma kept Halifax. In sentence 1, Gemma's Korean said the diabetic mice "turned into healthy
  4-month-old mice", which isn't what the source says.

### Speed on the Mac (milliseconds per sentence)

| Direction | System | Median | 90th percentile | Mean |
|---|---|---|---|---|
| Korean → English | Apple | 917 | 1444 | 994 |
| Korean → English | Gemma | 936 | 1395 | 958 |
| English → Korean | Apple | 1219 | 1965 | 1296 |
| English → Korean | Gemma | 1090 | 1621 | 1155 |

- Gemma generated about 42 tokens per second on the M3 Pro's GPU.
- FLORES sentences are long news sentences (often 25+ words), so both are slower here than in
  conversation.

### Speed on the phone

- **Apple, measured:** Relay's own logs on an iPhone 16 Pro show 67–825 ms per conversational sentence.
- **Gemma, estimated:** not run on the phone. The A18 Pro's GPU has far fewer cores than the M3 Pro's,
  so expect roughly half the Mac's token rate. That's around 2 s per sentence of this length. Treat this
  as an estimate until measured.

## Tradeoffs of switching to TranslateGemma 4B

| | Apple Translation | TranslateGemma 4B |
|---|---|---|
| Accuracy (this test) | Tie on meaning; better wording | Tie on meaning; more paraphrase |
| Speed on the phone | 0.07–0.8 s (measured) | ~2 s (estimated) |
| Size | Built in; language packs managed by iOS | +2.5 GB in or alongside the app |
| Memory | Small, managed by iOS | About 3 GB while running; needs the `com.apple.developer.kernel.increased-memory-limit` entitlement |
| Hardware | Neural Engine | GPU via llama.cpp; more battery and heat |
| Control | None over style | The official prompt is fixed: no "use formal Korean" instruction, so it doesn't help step 3.2's speech levels |
| Privacy | On-device | On-device |

## Caveats

- FLORES is formal, Wikipedia-style news text. Conversational speech may behave differently; no
  conversational reference set with professional translations was available.
- Gemma ran as a 4-bit build (what would ship on a phone). Google's published scores use the
  full-precision model and may be somewhat higher.
- 200 sentences per direction shows the gaps above but can't rank systems this close on COMET.
- Speed was measured on a Mac. The phone numbers for Gemma are an estimate.

## What this means for the plan

- Keep Apple Translation as Relay's translator.
- Step 3.2 (polish plus Korean's formal, polite and casual levels) still starts with Apple's on-device
  model (Foundation Models). TranslateGemma 4B isn't a strong fallback for it, because its fixed prompt
  can't take style instructions.
- Worth retesting if a smaller or faster TranslateGemma appears, or if conversational test data becomes
  available.

## Reproducing it

The scripts are in `docs/benchmarks/translation/`:

| File | What it does |
|---|---|
| `apple-mt.swift` | Translates a file line by line with `TranslationSession`; writes translations and per-line milliseconds |
| `gemma.py` | Renders the GGUF's official template per sentence and calls `llama-server`'s `/completion`; writes translations, milliseconds and tokens/s |
| `score.py` | chrF++ and spBLEU (needs `sacrebleu` and `sentencepiece`) |
| `comet_score.py` | COMET (needs `unbabel-comet`, Python 3.12, and `setuptools<81`; COMET's dependencies didn't run on Python 3.14) |

Steps, from a scratch folder:

1. Download FLORES-200 from the URL above. Take the first 200 lines of `devtest/kor_Hang.devtest` and
   `devtest/eng_Latn.devtest` into `ko200.txt` and `en200.txt`.
2. Apple: `swiftc -O -o apple-mt apple-mt.swift`, then `./apple-mt ko en ko200.txt apple.ko-en.txt` and
   `./apple-mt en ko en200.txt apple.en-ko.txt`. The Mac needs the Korean and English translation
   languages installed.
3. Gemma:
   - `brew install llama.cpp`, then download the GGUF above.
   - Save its embedded `tokenizer.chat_template` to `template.jinja` (the `gguf` Python package reads it).
   - Start `llama-server -m translategemma-4b-it-Q4_K_M.gguf --port 8642 -ngl 99 -c 4096`.
   - Run `python gemma.py ko en ko200.txt gemma.ko-en.txt` and `python gemma.py en ko en200.txt gemma.en-ko.txt`.
4. Score: `python score.py`, then `python comet_score.py` (downloads the COMET model, about 2 GB).
