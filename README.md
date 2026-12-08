# Relay

*Working codename. Change the display name in one place: `APP_DISPLAY_NAME` in `project.yml`.*

An iPhone app for face-to-face conversations across languages. It works **100% offline** after a one-time setup, and **conversation data never leaves the phone**.

**Status:** Phase 2, open-mic conversation in two languages. Korean ↔ English is the primary pair. Spanish, Mandarin and Cantonese are already in the language catalog.

## How it works

The first launch is two screens: pick your language and the other person's, then download what they need (and allow the mic). Everything else is in Settings, and your name is asked the first time you share a conversation.

The screen is split in two. The top half is drawn upside down for the person across the table, and the bottom half faces you. Each half picks its language, then one tap on the mic orb in the middle starts listening for both of you:

1. A voice-activity detector (`VoiceActivityDetector`, adaptive to background noise) cuts the audio into utterances.
2. Each utterance goes to one on-device `SpeechAnalyzer` per seated language **in parallel**.
3. `LanguageResolver` picks the real language from recognizer confidence, the bundled Whisper model's vote from the sound, Apple's on-device text classifier, and script (Hangul vs Latin vs Han).
4. The text lands on that speaker's side and is translated with Apple's on-device `Translation` framework for the other side.

To start without opening the app first:
- say **"Start Relay"** to Siri;
- add the **Start Relay** control to Control Center or the Lock Screen;
- or put it on the Action button (Settings → Action Button → Controls).

Relay opens already listening, after the PIN if one is set.

Each language button has a speaker toggle next to it: turned on, translations into that language are read aloud as they arrive, with the phone's own on-device voices, while listening is on. Relay's voice plays through the mic's own audio engine with Apple's echo cancellation (on only while a seat reads aloud), and the mic also skips the time it's speaking, so its voice is never transcribed as a new message. With AirPods in, the voice plays in your ears while the phone's mic keeps hearing the room.

Tap any message to show it full screen in large type, in the other person's language, to turn the phone toward them; tap again to close.

Tap the mic orb for open mic, or press and hold it to talk and let go to finish: in a noisy place, holding keeps the noise from starting messages, and a pause mid-sentence doesn't end the message. Holding works whether open mic is on or off.

Settings → Korean speech level (shown when Korean is seated): formal (감사합니다), polite (감사해요) or casual (고마워). Apple Translation mixes them, so with Apple Intelligence on, Apple's on-device model rewrites each Korean translation into the chosen level. A rewrite that fails Relay's checks (a sentence at another level, a dropped question, an ending that isn't Korean, a lost name or number) is thrown away and the translation stays as it was (see `docs/benchmarks/korean-honorific-levels.md`).

Settings → Words to listen for: names, places and terms that get misheard. Apple's main recognizer can't take a list, so in English and Spanish Apple's dictation model hears the same audio with the list, and listed words it hears replace the main recognizer's guesses there (see `docs/benchmarks/words-to-listen-for.md`). Kept only on this phone.

Settings → Colors: Dusk (the original indigo and coral), Harbor, Meadow, or High contrast, each in light and dark. Every theme's text meets WCAG AA contrast (4.5:1) on every surface it sits on, and high contrast meets AAA (7:1); `ColorThemeTests` checks each pair.

Settings → Your name → Your color: in a shared conversation, your name shows in it on every phone, and so does the wash on your messages.

A message the recognizer was unsure of is marked "May be misheard" (mean confidence under 0.85; see `docs/benchmarks/misheard-messages.md`). On a message this phone may correct, the marker opens Edit.

Long-press a misheard message and choose Edit to fix its words; Relay translates it again. In a shared conversation you can edit only your own messages, and the fix reaches the other phones (each phone checks it came from the phone that heard the message).

If a seat picks a language that isn't downloaded yet, that half says so in its own language and offers a Download button. Downloads keep running in the background.

### Several phones, one conversation

For groups, each person can use their own phone. One phone taps the people button and shows a QR code (with a six-letter code underneath for typing); the others scan it, either from Relay's own Join screen or with the iPhone Camera app, which offers to open it in Relay and goes straight to joining. The host still lets each person in. Each phone then listens only for its owner, in their language, tags their messages with the name set in Settings, and shows everyone's messages translated into its owner's language. When one voice reaches two phones, the quieter copy is hidden on every phone (`CrossTalk`).

To try it with the simulator, which can't recognize speech: launch the phone with `-debugHost`, read the code from its `link` log, then launch the simulator with `-debugJoin CODE -debugSay "some text"` (or `-debugOpenLink relay-chat://join/CODE` to join the way a Camera scan does). Two simulators on one Mac can't reach each other; use a phone and a simulator.

## Requirements

| | |
|---|---|
| Xcode | **26 or newer** (needs the iOS 26 SDK for `SpeechAnalyzer`) |
| iPhone | iOS 26, Apple Intelligence-class hardware recommended (developed on iPhone 16 Pro) |
| Tools | [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen` |

Speech recognition does not run in the Simulator. Test on a real device.

## First-time setup

1. **Update Xcode** to 26+ from the Mac App Store.
2. Fetch the language-detection model into the app: `Scripts/fetch-models.sh` (about 77 MB, pinned versions, every file checked against `Models/checksums.sha256`). Only this Mac contacts Hugging Face; users' phones never do.
   Optional, for Settings → Speech recognition → Higher accuracy: `Scripts/fetch-cohere.sh` (about 350 MB; needs Python 3 and Xcode's Metal Toolchain, `xcodebuild -downloadComponent MetalToolchain`). Without it the app builds and that setting stays on Standard.
3. Generate the project: `xcodegen` (repo root). `Relay.xcodeproj` is generated, so don't commit or hand-edit it; edit `project.yml` and re-run.
4. **Signing:** create `Config/Local.xcconfig` (git-ignored) with your Team ID:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```
   Find the ID in Xcode → Settings → Accounts → your team, or at developer.apple.com → Membership.
5. iPhone: Settings → Privacy & Security → **Developer Mode** on.
6. Open `Relay.xcodeproj`, choose your iPhone, and press Run.
7. **While online**, the app opens **Settings** at the downloads. Allow the microphone, then download each speech model and translation pack until the card says **Ready offline**.
8. Turn on airplane mode and talk.

## Privacy and security

| What | How |
|---|---|
| Speech → text | On-device `SpeechAnalyzer`. Audio is never recorded to disk or sent anywhere. |
| Higher accuracy (optional) | Settings → Speech recognition: Cohere Transcribe 2 Nano (Apache-2.0) on MLX, shipped inside the app and run on this phone. Each sentence's audio stays in memory only; no network. |
| Language detection | On-device Whisper model ([WhisperKit](https://github.com/argmaxinc/WhisperKit), MIT), shipped inside the app, that tells the seated languages apart by sound and writes out what the speech models drop or only half catch, from a lone "oh" to a sentence heard as one word. Each utterance's audio stays in memory only. |
| Translation | On-device Apple Translation packs. |
| Microphone | Open only while the mic orb is on (orange dot = listening). Off whenever the app leaves the screen. |
| Saved conversations | Each file is sealed with **AES-256-GCM** (CryptoKit). The key lives in the Keychain as `WhenUnlockedThisDeviceOnly`: it never syncs to iCloud, never goes into backups, and can't be read while the phone is locked. |
| Files at rest | Written with `.completeFileProtection` and excluded from iCloud/computer backups. The app's sandbox keeps other apps out. |
| Preferences | Your name, seated languages, layout and retention are small files excluded from iCloud/computer backups, not UserDefaults (which backs up). |
| App switcher | The screen is covered whenever the app isn't frontmost. |
| Erase | Settings → *Erase all saved conversations* deletes the files **and the key** (crypto-shredding). |
| App PIN (optional) | A 6-digit PIN asked for whenever Relay opens, stored only as a salted PBKDF2 hash (300,000 rounds) in the Keychain, this device only. Waits grow after the fifth wrong guess (30 s up to 15 min) and run on time since the phone started, so changing the clock doesn't skip them. Each guess is counted before it's checked, so quitting Relay mid-check doesn't skip one either. |
| Reinstalling | iOS keeps Keychain items after an app is deleted, so the first launch of a fresh install deletes Relay's (PIN, erase code, conversation key): deleting and reinstalling starts completely fresh. Updates keep them. |
| Kill switches (optional) | **Erase code:** a second PIN that erases every conversation and its key, then opens Relay normally; it works once and then disappears from Settings. **Erase after 10 wrong PINs.** Neither is ever logged. |
| Keyboards | Only Apple's keyboards work in Relay; third-party keyboards with "full access" could send what's typed to their makers. |
| Shared conversations | Phones connect directly over Wi-Fi or Bluetooth (MultipeerConnectivity, `encryptionPreference = .required`); nothing goes through a server. Nearby devices see only random IDs that change every launch (instance name, host name, and peer ID; checked with `dns-sd`), never a person's or phone's name, and only while the host's code is on screen. A guest connects only by presenting that code, then waits until the host's owner taps Allow, so even someone who catches the code over the air gets nothing without the host's say-so. Names and messages travel only inside the encrypted session, never in the invitation. Each phone keeps its own copy, sealed with its own key and deleted on its own schedule; leaving doesn't erase what others kept. |
| Camera | Used only to read the join code; nothing is recorded. |
| Network | The app makes no network calls of its own. Apple's speech and translation models download through iOS, from Apple. One third-party package, WhisperKit: its only server is Hugging Face, which Relay never lets it reach (the model ships in the app, `download: false`); it has no analytics or telemetry. Verified by loading the bundled model with all networking blocked. |

### What Relay can't protect

- **The other people in a shared conversation.** They have your name and their own copy, and can screenshot or show it to anyone. Leaving doesn't erase their copy.
- **That Relay is in use nearby.** While a code is showing, nearby devices on the same network can see that someone is running Relay, though not who.
- **Apple.** The App Store ties the app to your Apple ID, and Apple sees which language packs the phone downloaded. Apple never sees what was said.
- **An unlocked phone in someone else's hands.** Without the optional PIN, Relay opens for anyone who can open your phone.
- **Forensic tools on an unlocked phone.** The PIN locks Relay's screen; it doesn't encrypt the files. The files' key is protected by the phone's own passcode, so someone who can extract data from your phone while it's unlocked could read saved conversations without knowing the PIN. A 6-digit PIN would be too short to protect files on its own anyway: tried offline, it falls in about two days. If that's a risk for you, use a short retention period or erase conversations when you're done.

## Project layout

```
project.yml                 XcodeGen spec (source of truth for the Xcode project)
Config/Signing.xcconfig     includes your git-ignored Local.xcconfig
Packages/RelayCore/         pure Swift logic; builds and tests on a Mac with `swift test`
  Language.swift            the language catalog: one entry per language
  Conversation.swift        utterances, translations, per-reader transcript
  VoiceActivityDetector.swift  splits the mic stream into utterances
  LanguageResolver.swift    decides which language an utterance was in
  Readiness.swift           what must be installed before going offline
  SealedCodec.swift         AES-GCM seal/open for anything written to disk
  PeerProtocol.swift        what phones send each other; join codes
  CrossTalk.swift           hides the quieter copy when one voice reaches two phones
  HeardLog.swift            which phone heard each recent message, in memory
  GuestList.swift           who's in a shared conversation: join requests, allow, decline
  LinkedJoin.swift          when a join link opened from the Camera app may join
  PinLock.swift             app PIN rules, wrong-guess waits, kill switches
  Retry.swift               retry-once for work that fails while a system service restarts
  StartRequest.swift        when a "Start Relay" request from Siri or a control may start the mic
  FirstLaunch.swift         when the two-screen welcome shows
  MicSetup.swift            which mic listens, and echo cancellation only when the room hears Relay's voice
  ReadAloud.swift           which new translations are read aloud
  ShowThem.swift            which language the full-screen "Show them" card uses
  KeyboardChoice.swift      which installed keyboard Edit opens for a message's language
  Misheard.swift            when a message is marked "may be misheard"
  HonorificLevel.swift      Korean speech levels: the model's prompt and the checks a rewrite must pass
  WordList.swift            words to listen for: cleaning the list, taking listed words from dictation
  SpeechGate.swift          the voice detector, or the held mic orb, decides where messages start and end
  MicPress.swift            a tap on the mic orb toggles open mic; a hold talks until let go
  ColorTheme.swift          the color themes, by role, and WCAG contrast math
  PersonColor.swift         the color each person picks, in a shade fitted to every theme
Models/                     bundled models, git-ignored: Whisper (Scripts/fetch-models.sh) and the optional
                            Cohere model for Higher accuracy (Scripts/fetch-cohere.sh)
Packages/CohereTranscribe/   Cohere Transcribe 2 Nano on MLX Swift, plus a Mac CLI (docs/cohere-prototype.md)
Relay/
  App/                      RelayApp (entry, privacy shield), AppModel (coordinator), Announcer (VoiceOver)
  App/ListeningController   open-mic orchestration: recognizers per language, resolution
  App/SettingsStore         the saved settings
  App/AppModel+Listening    which languages to listen for, the mic setup, which seats are read to
  App/AppModel+Debug        launch switches for testing without taps (debug builds only)
  App/StartRelayIntent      "Start Relay" for Siri, Shortcuts, the Action button and Control Center
  Controls/                 the Control Center / Lock Screen control (a small extension)
  Services/                 MicrophoneStream, UtteranceRouter, LanguageStream, SpokenLanguageDetector,
                            Translator, ReadinessModel, ConversationStore, ConversationKeychain,
                            KeychainItem, Preferences, AppLock, PeerLink, SaveQueue, TranslationRunner,
                            Speaker, KoreanPolisher
  UI/                       Theme (palette, type, icons, recipes), ConversationView, SeatPanel,
                            SingleChatView, MessageCard, HistoryView, ShareView, SetupView,
                            RequirementsList, WelcomeView, RoundIconButton, MicOrb, ShowThemCard,
                            MessageActions, EditMessageSheet, LanguageTextView, MisheardMarker, AppLockSettings, LockView,
                            ThemeCard, PersonColorPicker
```

## Adding a language

Add a case to `LanguageID` and fill in its `info` entry in `Packages/RelayCore/Sources/RelayCore/Language.swift`. That entry holds the speech locale, translation code and UI prompts. The setup screen checks real device support at runtime.

## Development

```sh
cd Packages/RelayCore && swift test   # core unit tests (run on the Mac, no simulator)
xcodegen                              # regenerate the Xcode project after editing project.yml
```

CI runs the core tests and builds the app on every push and pull request, with Xcode pinned (`XCODE_APP` in `.github/workflows/ci.yml`).

## Roadmap

1. Tap-to-talk, two languages ✓
2. Hands-free: VAD segmentation, parallel transcribers, language resolver ✓
3. **Guest phones with names (MultipeerConnectivity)** ← current. Voice-based speaker separation was tried with SpeakerKit and dropped: it couldn't tell voices apart reliably.
4. 3+ languages
5. Accuracy upgrade: TranslateGemma 4B via llama.cpp refines Apple's draft
6. Polish: phrase cache, TTS with echo protection, history and export, formality settings
