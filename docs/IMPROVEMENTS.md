# Improvement plan

The working plan for making Relay fast to reach, easy to use mid-conversation, and more accurate, without
giving up what sets it apart: fully offline, no account, no server, encrypted history.

**How we work through it:** in order. Phases 1 and 2 stopped after each step; from phase 3 on, all of a
phase's steps are done together, with one stop at the end of the phase. Each stop has a code review, tests,
a run on the phone, and a short report listing what to check by hand. The next phase starts only after an
OK. Each step's status is kept up to date here.

## Rules every step keeps

- **Nothing leaves the phone.** No network calls, no analytics, no cloud fallbacks. Anything new that
  touches text or audio stays on-device, and any new log line carries counts and timings, never transcript text.
- **The global CLAUDE.md standards apply:**
  - Pure rules live in RelayCore with tests.
  - Theme tokens, not literals.
  - One shared announcer.
  - Accessibility in the first build.
  - Zero warnings.
  - Latest choice wins for view state.
- **Peer-protocol changes** bump `PeerMessage.version` and keep `PeerRouting` (what a host accepts from
  guests) correct, with tests.
- **Each step is its own commit(s)**, pushed once its OK is given, with CI green.

## Phase 1: Getting to Relay fast

### 1.1 Start from Siri, Shortcuts and the Action button. Status: done
- An App Intent, "Start Relay", that opens Relay with the mic already on, if setup is done.
- An `AppShortcutsProvider` with Siri phrases ("Start Relay", "Translate with Relay").
- The same intent can be put on the Action button through Settings → Action Button → Shortcut.
- Opening Relay this way goes through the PIN lock as usual; listening starts only once unlocked.
- **Done when:**
  - The intent shows in the Shortcuts app.
  - Running it from Shortcuts on the phone opens Relay listening.
  - With a PIN set, it waits for the PIN before listening.
- **Manual check:** say "Start Relay" to Siri, and map it to the Action button.

### 1.2 Control Center and Lock Screen button. Status: done
- A widget extension with a `ControlWidget` that runs the 1.1 intent: one press from Control Center, the
  Lock Screen, or the Action button.
- **Done when:** the control can be added in Control Center and opens Relay listening.

### 1.3 Join by scanning with the Camera app. Status: done
- The join QR holds a link Relay registers, `relay-chat://join/CODE`, instead of a bare code. (Not
  `relay://`: a scheme another app might also claim makes iOS pick either.) The iPhone Camera
  app offers "Open in Relay", which goes straight into joining. Relay's own scanner reads both the new and
  the old form.
- Link handling lives in a pure, tested parser in RelayCore (it extends `JoinCode.parse`).
- The code stays the only secret, and the host still approves every join.
- **Done when:** scanning the host's QR with the Camera app on another phone joins in one tap.

### 1.4 Two-screen first launch. Status: done
- First launch is two screens:
  1. Pick your language and the other person's.
  2. Download what's needed (mic permission included).
- Your name is asked only the first time you share.
- Everything else stays in Settings.
- **Done when:** a fresh install reaches a working conversation in two screens; screenshots before and after.
- **Design pass (done, 2026-12-07):** the first screen opens on a live preview of the face-to-face layout,
  each side greeting in the language picked for it (the other person's upside down). The two pickers
  have a swap button between them, and Relay's three promises sit below. The download screen shows how
  many items are ready. Checked in light, dark and the largest standard text size.
- **Reinstalling starts fresh (done, with phase 2):** iOS keeps keychain items after the app is deleted, so a
  reinstall still asked for the old PIN. The first launch of a fresh install (no app data yet) now deletes
  Relay's keychain items; an update keeps them. A failed delete is retried on the next launch.

## Phase 2: Easier mid-conversation

### 2.1 Read translations aloud. Status: done
- On-device voices (`AVSpeechSynthesizer`, voices already on the phone) read each translation in the
  listener's language. A per-seat toggle, off by default.
- The mic ignores what Relay itself is saying, so its own voice is never transcribed. Listening pauses its
  input while speech plays, or the speech's time span is dropped.
- Reads only while listening is on, and stops when listening stops or the app leaves the screen. The
  silent switch can't apply: iOS ignores it while an app records. Read-aloud is an explicit per-seat choice
  instead, off by default.
- **Done when:** a spoken translation is never transcribed back as a new message (tested on the phone).
- **As built:** mic-skipping alone wasn't enough on the speaker (the room kept sounding after iOS said
  speech had finished). So the voice plays through the mic's engine with Apple's echo cancellation, on
  only while a seat reads aloud, and reading counts as finished when the audio has actually played.
  Phone test: 0 echoed messages; with mic-skipping off, echo cancellation alone still kept it at 0 (it was 1
  without). Accuracy from a Mac speaker: ~37% word errors with echo cancellation vs ~34% without, inside
  the 28–43% run-to-run spread. AirPods get the voice over Bluetooth output while the phone's mic listens.

### 2.2 "Show them" card. Status: done
- Tap a message to show its translation full screen in large type, readable at arm's length; tap again to
  dismiss.
- Works with VoiceOver and Dynamic Type; the content behind it is hidden from VoiceOver while it's up.

### 2.3 Correct and retranslate. Status: done
- Long-press your own message → Edit. The fixed text replaces the original and is translated again.
- In a shared conversation the correction reaches the other phones: a new `PeerMessage` case, version
  bump, and a `PeerRouting` rule that only a message's own phone may correct it.
- **Done when:** a correction made on one phone shows on the others; tests cover the routing rule.

### 2.4 Hold to talk. Status: done
- Press and hold the mic orb to talk; release to finish. A reliable fallback in noisy places. Tapping still
  toggles open-mic.
- Uses the same pipeline, with the hold marking the start and end of speech instead of the voice detector.
- **As built:** a pure `SpeechGate` (voice detector or held orb) and `MicPress` (tap or hold, 300 ms) in
  RelayCore. A held message opens on the first audio after the press, with the usual 0.8 s pre-roll, so it
  never has zero audio (a recognizer asked to finalize audio it never got waits indefinitely, which stalled
  the first build). A hold that began with the mic off turns it off again; one during open mic leaves it on.
  Read-aloud waits while the orb is held. Phone logs confirm one message across a 2.5 s pause and the
  right mic state afterward; recognition accuracy from the Mac speaker couldn't be measured that day
  (the old build heard nothing either), so it's in the hand checks.

## Phase 3: Accuracy

### 3.1 Words to listen for. Status: done
- A short list in Settings: names, places, work terms. Passed to the speech engine as contextual strings,
  so they're heard correctly.
- Stored with the other preferences (excluded from backups).
- **As built:** Apple's main recognizer (`SpeechTranscriber`) turned out to ignore word lists. So with a
  list, Relay also runs Apple's dictation model on the same audio with the list, and takes only the listed
  words from it (`WordList.merge`). Listed names heard right on the Mac test: 2 of 13 without, 7 of 13
  merged. English and Spanish only: in Korean the main recognizer was already better and dictation was
  slower. Details in `docs/benchmarks/words-to-listen-for.md`.

### 3.2 On-device polish, with Korean's three speech levels. Status: done (phone timing pending: Apple Intelligence wasn't ready on the test phone)
- Uses Apple's on-device model (Foundation Models framework) to refine Apple Translation's draft. The
  `TranslationQuality.refined` slot already exists for this.
- A setting for how Korean translations address the listener, with three levels:
  - **Formal**, 합쇼체: -습니다 / -ㅂ니다 endings, as in 감사합니다.
  - **Polite**, 해요체: -요 endings, as in 감사해요.
  - **Casual**, 반말: plain endings, as in 고마워.
- Each level gets tested example sentences checking the endings come out right. A pure RelayCore check flags
  a refined sentence whose endings don't match the chosen level, so the app keeps the draft instead.
- Feature-detected: phones without Apple Intelligence keep the draft. The draft shows at once, and the
  polished version replaces it when ready.
- TranslateGemma 4B was benchmarked against Apple Translation and isn't a better translator or a good
  fallback here (see `docs/benchmarks/translation-apple-vs-translategemma.md`).
- The first thing to check is whether the on-device model supports Korean and is good enough. If it isn't,
  this step reports that and stops.
- **As built:** the model supports Korean but makes mistakes often enough that every rewrite is checked
  (`HonorificLevel.accepts`): every sentence at the level, as many questions, a "let's" kept as one, no
  invented endings, and no lost numbers or names. A failed check keeps the draft. On 30 everyday
  sentences, 18–22 rewrites per level were kept, at about 0.3 s each on the Mac. The default guardrails
  refused ordinary sentences, so it uses Apple's setting for transforming the user's own text. Polishing
  only goes into Korean. Details in `docs/benchmarks/korean-honorific-levels.md`.

### 3.3 Flag shaky messages. Status: done
- When recognition confidence is low, the message gets a subtle "may be misheard" marker and an easy path
  to 2.3's correction.
- The confidence cut-off is a tested rule in RelayCore. (This also settles the old open question about the
  "may be incomplete" flag.)
- **As built:** a message is marked when the recognizer's mean confidence is under 0.85 (`Misheard`).
  Calibrated on 260 Mac clips, clean and noisy: 88% of flagged messages were really misheard, 64% of
  misheard ones were flagged, and no clean, correctly heard clip was. Confident mistakes (names heard as
  ordinary words) aren't caught; 3.1's word list covers names. Only the phone that heard a message marks
  it, and on a message it may correct, the marker opens Edit. There was no separate "may be incomplete"
  flag in the code to settle. Details in `docs/benchmarks/misheard-messages.md`.
- The marker is a chip with a "Fix" button, and Edit opens on the keyboard for the message's language
  when the phone has it (`KeyboardChoice`).

## Phase 4: Groups

### 4.1 Each person hears their own translation. Status: done (two-phone check pending)
- With phones linked and read-aloud on, each phone speaks the translations into its owner's own audio,
  AirPods included. Builds on 2.1.
- With AirPods, the mic is the AirPods' own, so each phone mostly hears its owner. That suits the existing
  cross-talk rule.
- **Done when:** with two phones and AirPods, each person hears only their own language.
- **As built:**
  - Linked, each phone listens on a worn mic (AirPods or a headset) when one is connected (`MicSetup`).
  - Linked, it reads aloud only into its owner's language; a far-seat toggle left on from sharing one
    phone no longer applies.
  - Found on the phone: read-aloud never reached AirPods. Apple's echo cancellation can't run on
    AirPods' music-quality link, so iOS moved the sound to the speaker. Echo cancellation is now on only
    when Relay's voice plays into the room; with headphones the mic can't hear it.
  - Phone log with AirPods, single phone: phone mic in, AirPods out, echo cancellation off, 0 messages
    heard while reading.
  - The linked path needs two phones; the checks are in `docs/two-phone-checks.md`.
  - **Switching mics by hand:** with headphones in, swipe the mic orb sideways, or tap the mic chip
    under it, to switch between the iPhone's mic and the headphones'. VoiceOver has a "Switch mic"
    action, and each switch is announced. The headphones' mic hears only the wearer and drops the voice
    to call quality, so it's a choice, not the default, on one phone.
  - Switching crashed the app at first: moving to AirPods' call connection changes the mic to 24 kHz,
    and a reused audio engine still reported 48 kHz. The engine is now made fresh for each start, and a
    start that still finds the format moving tries again instead of crashing. On the phone, 6 of 6
    switches settled after one or two restarts, with no crash.

## Phase 5: Looks

### 5.1 Color themes. Status: done
- A few full palettes plus a high-contrast one, chosen in Settings. They're built on the existing
  `Theme.Palette` tokens, so every screen follows.
- Every palette's text meets WCAG contrast. A test checks each palette's pairs.
- **As built:**
  - Four themes, each light and dark: Dusk (the original), Harbor (teal and rose), Meadow (green and
    violet), High contrast. Settings → Colors shows a swatch per theme, drawn in its own colors.
  - The colors live in RelayCore (`ColorTheme`), named by role: primary (near seat), partner (far seat),
    on-accent, canvas, card, ink, muted, success, warning, danger.
  - `ColorThemeTests` checks every place a color meets a surface, in both modes: text at 4.5:1 (7:1 for
    high contrast), including speaker names on their own tinted bubble and text on a filled accent;
    symbols at 3:1.
  - The old palette failed it in places, so Dusk shifted: light coral E0674F → AB351E (the biggest
    visible change: brick rather than coral, since it's also text), indigo 4F5BD5 → 434FD3, muted,
    warning and danger a little darker; dark muted a little lighter. Dark indigo and coral were too light
    for white text, so text on a filled accent is now dark in dark mode (`onAccent`).
  - Switching is live: the theme is a UIKit trait set on the window scene, so sheets follow too (an
    environment value set at the root didn't reach them). Checked on the simulator: every screen redrew
    2 s after a switch, with no relaunch.
- **Mic-switch chip (done, 2026-12-07):** now full touch height, in the chip font, with an outline; not
  yet seen on screen, because the simulator has only one mic.

### 5.2 Each person's color follows them. Status: done (two-phone check pending)
- In a shared conversation, each person's chosen accent color travels with their introduction (`Participant`,
  version bump), so speakers are recognizable at a glance on every phone.
- **As built:**
  - Settings → Your name → Your color: six colors (`PersonColor`). Each has a shade fitted to every
    theme, with a stronger one for high contrast; `PersonColorTests` checks names in each color on every
    surface they sit on.
  - The color travels with the introduction (`Participant.color`, shown beside each person in Share) and
    with each message, beside the speaker's name (`SharedUtterance.speakerColor`, kept in History). Like
    the name, it's sent only once a name is set, and it's the color at the time the message was said.
  - Where a name shows, it's in that person's color, and so is the wash on their own messages. Without
    a color, messages keep their seat's color as before.
  - **No version bump**, against the plan: the new fields are optional. Older builds skip keys they don't
    know, and newer builds read a missing color as none, so phones on either build still link. A bump
    would have stopped them linking for no gain. Tested with an older build's introduction.
  - Checked on the simulator with a staged conversation (`-debugPeople`); the real path needs two
    phones (`docs/two-phone-checks.md`).

## After the cycle

### Cohere Transcribe 2 Nano on the iPhone. Status: in progress (steps 1–4 done; opt-in setting shipped)
- The Mac benchmark found it clearly more accurate than Apple's recognizer
  (`docs/benchmarks/speech-apple-vs-cohere-transcribe.md`).
- The phone prototype and its benchmarks are stepped out in `docs/cohere-prototype.md`: speed, accuracy
  on real conversation, and battery. Switch only if it holds up on the phone and its gaps are closed.
- Step 1: an MLX Swift port runs on the iPhone with the Mac's exact text, at about 0.1–0.2 s for a
  5-second clip and 356 MB peak.
- Steps 2–3: opt-in Settings → Speech recognition → Higher accuracy. The model is bundled, and Cohere
  reads each finished sentence in place of Apple's recognizers: about 0.2–0.3 s after speech ends on
  the phone. Standard is the default and the fallback (Cantonese, builds without the model).
- Step 4: "may be misheard" marks from calibrated confidence, sound-alike name correction for words to
  listen for, and per-language passes for short turns. Found: Cohere's Korean falls apart in heavy noise
  (21.5% errors at 5 dB against Apple's 6.0%). Next: the real-conversation and battery test (step 5).
