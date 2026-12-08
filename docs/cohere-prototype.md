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
  About 550 lines. Not linked into Relay.
- It loads the 4-bit build directly (`Scripts/fetch-cohere.sh` makes it; the conversion is reproducible,
  byte for byte, and checked against `Probe/checksums.sha256`).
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
- To rerun: `Scripts/fetch-cohere.sh`, then `xcodegen` in `Packages/CohereTranscribe/Probe` and run the
  CohereProbe scheme (Release) on the phone. Its log says, per clip, whether the text matched the Mac's
  and how long it took; never the text itself. On the Mac, the `cohere-cli` scheme prints the text.

### 2. Package the model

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

### 4. Close the gaps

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
