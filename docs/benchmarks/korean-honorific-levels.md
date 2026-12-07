# Korean speech levels with Apple's on-device model

**Date:** 2026-12-07
**Question:** Plan step 3.2 has Apple's on-device model (Foundation Models, part of Apple Intelligence)
rewrite Apple Translation's Korean into the level the user picked:
- formal 합쇼체 (감사합니다)
- polite 해요체 (감사해요)
- casual 반말 (고마워)

Does the model support Korean, is it good enough, and how fast is it?

**Outcome: yes, with checks.**
- The model supports Korean.
- On its own it makes mistakes often enough that Relay doesn't show a rewrite unchecked. It sometimes
  leaves a sentence at the wrong level, changes a "let's" into an order, drops a question, or invents an
  ending.
- Relay checks each rewrite (`HonorificLevel.accepts` in RelayCore) and keeps Apple Translation's
  original when a check fails.
- With the checks, 60–73% of rewrites are kept, and the rest stay as Apple Translation gave them.
- Each rewrite takes about 0.3 s on the Mac.

## Why this is needed

- Apple Translation's Korean mixes levels freely, even within one conversation. 오늘 도와줘서 정말 고마워
  (casual) comes next to 가장 가까운 지하철역은 어디에 있나요? (polite).
- Of the 30 test sentences, 15 were already polite, 14 casual and 1 formal.
- The Translation framework has no setting for this.

## What was tested

- **Model:** `SystemLanguageModel(guardrails: .permissiveContentTransformations)`, greedy sampling, one
  fresh session per sentence: exactly what `KoreanPolisher` does.
  - `supportsLocale(ko_KR)` is true.
  - The supported languages include Korean, alongside English, Spanish, Chinese, Japanese and others.
- **Guardrails:** with the default guardrails, every request failed as "may contain sensitive or unsafe
  content", including "Thank you so much for helping me today". `.permissiveContentTransformations` is
  Apple's setting for transforming text the user supplied, which is what this is.
- **Prompt:** `HonorificLevel.instructions` and `HonorificLevel.prompt` (the English original plus the
  Korean draft).
  - It names the level, its endings and an example, and asks for the meaning, names and numbers to be
    kept.
  - A longer prompt with worked examples did worse. Formal overflowed the model's context window, and
    casual started prefixing replies with "한국어:".
- **Sentences:** 30 everyday English sentences (`docs/benchmarks/honorifics/sentences.en.txt`) translated
  by Apple Translation (`apple-drafts.ko.txt`), then rewritten at each level.
- **Machine:** MacBook Pro M3 Pro, macOS 26.5.2, with Apple Intelligence on. It's the same model as on an
  iPhone with Apple Intelligence; the phone's speed is measured separately.

## Results

| Level | Rewrites kept | Sentences shown at the level | Median time | Slowest |
|---|---|---|---|---|
| Formal | 18 of 30 | 18 of 30 (draft: 1) | 325 ms | 962 ms (first request) |
| Polite | 22 of 30 | 25 of 30 (draft: 15) | 315 ms | 430 ms |
| Casual | 20 of 30 | 20 of 30 (draft: 14) | 313 ms | 388 ms |

- "Sentences shown at the level" counts what Relay displays: the rewrite when it's kept, the draft
  otherwise.
- "Draft" is how many of Apple Translation's sentences were already at that level.
- Every line is in `docs/benchmarks/honorifics/results.txt`.

### What the checks caught

Every rejected rewrite falls into one of these, each with a test in `HonorificLevelTests`:

| Problem | Example (model's reply) |
|---|---|
| Left at another level | formal: 미안해, 이해가 안됐어. 다시 말해줄래? (unchanged casual) |
| "Let's" turned into an order | formal: 택시를 타고 호텔로 가십시오 ("Take a taxi to the hotel", for "Let's take a taxi") |
| Question dropped | polite: 오늘 정말 추워요 (for "It's really cold today, isn't it?") |
| Ending that isn't Korean | polite: 가자요, 들었다요; formal: 걸려습니까 for 걸립니까 |
| Cut off | casual: 비빔밥과 물 한 잔을. (the verb is gone) |
| Lost or invented meaning | casual: 나눌게 for "It was nice to meet you" (length check) |

The checks don't look for meaning beyond that, so these got through:
- **Mixed level within one sentence:** formal 오늘 정말 추워, 그렇지 않습니까? The first clause is still
  casual, because sentences are split on . ? ! only (splitting on commas would reject correct joined
  clauses such as 출발하니, …).
- **Wrong word for the level:** formal 네 점심 먹었습니까? uses casual 네 ("your"); 점심 드셨습니까 would
  be natural.
- **Small meaning shift:** casual 나는 여기서 음식이 정말 맛있었다 ("the food was really tasty") for "I
  really liked the food here".

### First-person words

The model often changed the endings but left 나/내 in polite and formal sentences, or 저/제 in casual ones.
`HonorificLevel.fixingPronouns` swaps those whole words (저는↔나는, 제가↔내가, 제↔내, …) before the
checks.

## Tradeoffs and caveats

- **Apple Intelligence only.** Phones without it, or with it off or still downloading, keep the draft.
  Settings says so.
- **The draft shows first.** The rewrite replaces it about 0.3 s later (on the Mac), marked ✓.
  - Read-aloud waits for the rewrite, so it reads the final text once.
  - A rewrite that takes longer than 4 s is dropped.
- **Battery:** one short model request per Korean translation.
- **Small test:** 30 sentences, read and judged by the author, not a native-speaker review. The
  rejection rules were written from these sentences, so they fit them best. Expect new failure kinds in
  real conversation; when a check misses one, the cost is a wrong level, not lost meaning.
- **Only into Korean.** Other languages with formality (Spanish tú/usted, say) could use the same
  approach later.

## Reproducing it

From `docs/benchmarks/honorifics/`, on a Mac with Apple Intelligence on:

1. `swiftc -O -o probe probe.swift && ./probe` checks the model is available and lists its languages.
2. Drafts: translate `sentences.en.txt` with `../translation/apple-mt.swift` (`./apple-mt en ko
   sentences.en.txt apple-drafts.ko.txt`), or use the saved file.
3. `swiftc -O -o rewrite rewrite.swift ../../../Packages/RelayCore/Sources/RelayCore/*.swift` compiles
   it with Relay's own rules.
4. Run `./rewrite polite sentences.en.txt apple-drafts.ko.txt` (or `formal` or `casual`). Each line shows
   the time, whether the rewrite was kept, what Relay shows, and the model's reply.
