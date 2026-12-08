# Cohere Transcribe 2 Nano on the iPhone: prototype plan

**Status:** in progress. Step 1 done with MLX Swift; the Core ML proof is deferred (see step 1).
**Why:** the Mac benchmark (`docs/benchmarks/speech-apple-vs-cohere-transcribe.md`) found Cohere Nano
clearly more accurate than Apple's recognizer:
- English: 4.5% vs 8.9% word errors.
- Korean: 2.6% vs 3.4% character errors.
- A 4-bit build keeps that accuracy at 350 MB.

That was on a Mac, with read speech. This plan finds out whether it holds on an iPhone in real
conversation, and what it would cost.

**Decision rule:** switch only if it wins on the phone (step 5's targets) *and* the gaps in step 4 have
working answers. Otherwise, keep Apple's recognizer and record why.

## Ground rules

- **Nothing leaves the phone**, as everywhere in Relay. The model ships inside the app, the way the
  Whisper model already does (`Scripts/fetch-models.sh`, pinned revision and checksums), or comes from
  Apple's servers through Background Assets. Users' phones never contact Hugging Face or Cohere.
- **Built behind a switch:** a debug-only setting picks the recognizer. Apple's stays the default until a
  decision is made, so nothing changes for anyone in the meantime.
- **Test recordings stay on the test phone** and are deleted after scoring. Only scores go in logs and docs.
- The global CLAUDE.md standards apply: pure decision logic in RelayCore with tests, zero warnings, and
  every resource owned and released.

## Steps

### 1. Pick the runtime

Two candidates; build the smallest proof for each, and keep the one that's faster on the phone.

| | MLX Swift (`mlx-swift`) | Core ML |
|---|---|---|
| How | Port the model code from `mlx-audio` (Python) to Swift; load the 4-bit weights directly | Convert the encoder and decoder with `coremltools`; write the decode loop in Swift |
| Runs on | GPU (Metal) | Neural Engine where possible, else GPU/CPU |
| Effort | Port the model definition and tokenizer | Conversion often needs model changes; the decoder loop and KV cache are hand-written |
| Risk | GPU use costs battery while listening | Some layers may not run on the Neural Engine |

**Done when:** one Korean and one English clip transcribe on the phone with the same text the Mac gave.

**Result (2026-12-07): MLX Swift works, and matches the Mac exactly.**
- `Packages/CohereTranscribe` ports mlx-audio 0.6.10's `cohere_asr_v2` to MLX Swift 0.33.0: the audio front
  end, the Conformer encoder, the Transformer decoder with its cache, and enough of the tokenizer to decode.
  About 550 lines.
- It loads the 4-bit build directly (`Scripts/fetch-cohere.sh` makes it; the conversion is reproducible,
  byte for byte, and checked against `Models/cohere-checksums.sha256`).
- Test clips: one English sentence (4.5 s, `say -v Samantha`) and one Korean (5.0 s, `say -v Yuna`), each
  with a name or a number in it.
- Same text as mlx-audio in Python on both, on the Mac and on the phone.

| Where | Build | English, 4.5 s | Korean, 5.0 s | Load | Peak memory |
|---|---|---|---|---|---|
| Mac, M3 Pro | Python, mlx-audio | 58 ms | 66 ms | | |
| Mac, M3 Pro | Swift port, Release | 55 ms | 66 ms | 227 ms | |
| iPhone 16 Pro | Swift port, Release (`Probe`) | 103 ms median (first 146) | 203 ms median (first 251) | 147 ms | 356 MB |

- Times are the median of 5 runs after a warm-up; the first run after loading is slower.
- The phone is well inside step 5's latency target (median ≤ 500 ms for 10 s of speech) on these clips,
  and inside the memory target (≤ 0.6 GB).
- **Core ML not tried yet.** MLX already meets the speed and memory targets, so the Core ML proof (a
  conversion with `coremltools`, plus a hand-written decoder loop) only pays off if MLX's GPU use fails
  step 5's battery or heat targets. Run step 5's battery test on MLX first, and try Core ML only if it
  misses.
- Building MLX needs Xcode's Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`).
- The phone probe app was removed once step 2 put the model in Relay itself. On the Mac, the `cohere-cli`
  scheme prints the text: `cohere-cli Models/CohereNano en|ko|auto clip.wav …`.

### 2. Package the model, and 3. fit it into the pipeline: done (2026-12-07), as an opt-in setting

Settings → Speech recognition → **Higher accuracy** (`SpeechEngine`, off by default):
- **Packaging:** bundled, like Whisper. `Scripts/fetch-cohere.sh` puts it in `Models/CohereNano`
  (git-ignored, checked against `Models/cohere-checksums.sha256`). Builds without it still work and stay
  on Standard. The app grows by about 350 MB. Background Assets hosted by Apple stays the option if
  that size matters.
- **Memory:** loaded only while the setting is on, and released with MLX's cache when it's turned off.
- **Pipeline:** no Apple recognizers are opened. Each finished utterance's 16 kHz audio (already
  recorded for Whisper) goes to Cohere once. It's told the only seated language, or Whisper's leading
  vote, and the text's script picks the seated language (`CohereReading`). Intonation and question marks
  work as before.
- **Fallbacks:** Standard is used for Cantonese (Cohere has no Cantonese), when the model isn't in the
  build, and in the simulator.
- Confidence and words to listen for came in step 4 (below).

**On the iPhone 16 Pro (Release-optimized build, Mac `say` played to the phone across the room):**

| Run | Apple, end of speech to text | Cohere, end of speech to text |
|---|---|---|
| 3 English sentences, warm | 367–412 ms | 218–289 ms |
| English and Korean mixed, warm | | 218–277 ms (Korean read as Korean) |
| First sentence after a fresh install | | 4.4 s (Whisper compiling at the same time) |

- Word error rate on the 3 sentences was the same for both (17%). That's names and Cohere writing "7 15"
  for "seven fifteen", not real-speech accuracy; step 5 measures that.
- A lone "네." was told "English" by Whisper's vote and came out as an English word. Short turns are the
  known weak spot (step 4).

The original plan for steps 2 and 3:

- Bundle the 4-bit build (about 350 MB) with a pinned revision and checksums, like Whisper. Or, if app
  size matters more, ship it as a Background Assets pack hosted by Apple.
- Load it once and keep it while listening; release it when listening stops and memory is tight.
- **Done when:** a clean install has the model with no network call except Apple's, and memory stays
  around 0.5 GB while listening.

### 3. Fit it into the pipeline

- Relay already cuts speech into utterances (`VoiceActivityDetector`, `UtteranceRouter`), and Cohere
  transcribes whole clips, so it fits after an utterance ends. Apple's recognizers currently receive the
  audio while the person talks, so Cohere's latency is added after they stop. Step 5 measures that.
- Language:
  - Apple runs one recognizer per seated language, and `LanguageResolver` picks.
  - Cohere detects the language itself. Options to compare: one pass with auto-detect, or two passes
    with each seated language given (twice the work).
  - Clips under 4 seconds need the language given (Cohere's own guidance), and conversation turns are
    often that short. That makes two passes, or Whisper's existing language vote, the likely answer for
    short clips.
- Put it behind a `Recognizer` protocol both engines implement, so the resolver and the rest of the app
  don't care which ran.

### 4. Close the gaps: done (2026-12-07) except code-switching

**Confidence.** The decoder's mean token probability, calibrated on the misheard benchmark's 260 clips
(`docs/benchmarks/misheard/`, the same sentences, voices and noise levels; `cohere-cli --snr`). Below
0.88 it flagged 58 clips, 52 of them misheard: precision 0.90, recall 0.62. Apple's 0.85 had 0.88 and
0.64. `CohereReading.calibrated` maps 0.88 onto `Misheard.cutoff`, so one cutoff serves both engines.

The same run compared the two engines' errors (word errors in English, character errors in Korean):

| | Clean | 10 dB | 5 dB | 0 dB |
|---|---|---|---|---|
| English, Apple / Cohere | 10.0% / 6.4% | 14.1% / 8.8% | 18.1% / 9.6% | 25.3% / 18.9% |
| Korean, Apple / Cohere | 1.1% / 3.0% | 4.6% / 5.7% | 6.0% / 21.5% | 21.5% / 116% |

Cohere is better in English at every level. **In Korean it falls apart in heavy noise:** at 0 dB it
writes unrelated text, sometimes in Vietnamese or Arabic. Its confidence is low on most of those, so
they get the "may be misheard" marker. The Settings text says Korean can come out worse in loud places.

**Short clips.** Short or unclear sentences (under 4 s, or Whisper less than 0.8 sure) get one pass per
seated language. The reading written in the script of the language it was told wins, then the highest
confidence. Told the wrong language, Cohere still writes English as English ("yes." when told Korean),
but forces short Korean into English ("네" as "Big."). This picked the right language and text on all 20
one- and two-word test clips (`CohereReadingTests`).

**Words to listen for.** Cohere ignores a word list as context: put after `<|startofcontext|>`, it fixed
one name, broke none, and blanked one sentence entirely. So `WordList.correct` puts listed names back
afterward. Capitalized spans of up to 3 words are compared with each entry by a rough sound key
(consonants grouped by sound, vowels as one) and by spelling. On Cohere's output for the name sentences,
clean and noisy, every change was right ("Jun Ho … Dahaiyan … Xiangzu" → "Joon-ho … Dohyun … Seongsu").
It changed none of the roughly 500 everyday sentences in the misheard benchmark's outputs. It misses
names heard as very different sounds ("Zia Ian" for Seoyeon, "Tebow" for Thibault). Like dictation, it
runs for English and Spanish only.

**On the phone:** "Yes." and "좋아요." were read in the right language (2 passes each, about 0.35 s after
speech ended), and a sentence with 3 listed names had all 3 put back. Twice, listening opened on room
noise and held one 9-second stretch open around "네.". Once that stretch came out as nothing; once as a
65-character English message with high confidence. Whether that was invented text can't be told from
the logs, which never hold text. Step 5's real-conversation set should check for invented text in noise.

The original plan for step 4:

| Gap | Why it matters | Approach to try |
|---|---|---|
| No confidence scores | `LanguageResolver` weighs recognizer confidence; step 3.3 flags shaky messages with it | Average the decoder's token log-probabilities per utterance; calibrate against the conversation set (step 5) so it means the same as Apple's 0–1 |
| No custom vocabulary | Step 3.1's word list (names, places) | Correct after transcription: fuzzy-match words and phrases against the list. A pure, tested function in RelayCore |
| Short clips (< 4 s) | Its auto-detect gets worse there | Pass the language from Whisper's vote, or run both seated languages |
| Code-switching | Nano makes more than twice the full model's errors when speech mixes languages | Measure it on the conversation set; if it's bad, consider keeping Apple for mixed turns |

### 5. Benchmark on the phone

Run Apple and Cohere side by side on the iPhone 16 Pro, same audio, same scoring as the Mac benchmark
(WER for English, CER for Korean, same normalization).

**Test sets:**
- FLEURS: the same 100 clips per language as the Mac run, for a direct comparison.
- Real conversation: about 20 minutes of Korean–English conversation recorded on the phone with the
  speakers' consent, in two settings (a quiet room and a café-level noise background). Transcribed by
  hand as the reference. It includes short turns, names and some mixed-language speech.

**What to measure:**

| Measure | How | Target to switch |
|---|---|---|
| Accuracy, conversation set | WER/CER against the hand transcripts | At least 20% fewer errors than Apple, relatively, in both languages |
| Accuracy, short turns (< 4 s) | Same, short clips only | No worse than Apple |
| Latency | From the end of speech to text on screen, median and 90th percentile | Median ≤ 500 ms, 90th ≤ 1 s for a 10-second utterance |
| Battery | 30 minutes of open-mic conversation per engine, from a full charge, same brightness; plus Xcode's energy log | Within 1.3× Apple's drain |
| Heat | Thermal state over the same 30 minutes | Never reaches "serious" |
| Memory | Peak while listening | ≤ 0.6 GB, no memory warnings |
| App size | Archive size with the model | Agreed before starting (bundle vs Background Assets) |

### 6. Decide and write it up

- Save the results as `docs/benchmarks/speech-on-iphone.md`, in the same shape as the Mac benchmarks:
  what was tested, how, results, tradeoffs, caveats, and how to reproduce it.
- If it meets the targets and the gaps are closed:
  - Plan the switch, possibly as a "higher accuracy" option first.
  - Keep Apple's recognizer as the fallback for phones without enough memory.
- If not, record which target it missed. Then remove the prototype code, or keep it behind the debug
  switch for a later model.
