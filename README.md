# Relay

*Working codename. Change the display name in one place: `APP_DISPLAY_NAME` in `project.yml`.*

An iPhone app for face-to-face conversations across languages. It works **100% offline** after a one-time setup, and **conversation data never leaves the phone**.

**Status:** Phase 2, open-mic conversation in two languages. Korean ↔ English is the primary pair. Spanish, Mandarin and Cantonese are already in the language catalog.

## How it works

The screen is split in two. The top half is drawn upside down for the person across the table, and the bottom half faces you. Each half picks its language, then one tap on the mic orb in the middle starts listening for both of you:

1. A voice-activity detector (`VoiceActivityDetector`, adaptive to background noise) cuts the audio into utterances.
2. Each utterance goes to one on-device `SpeechAnalyzer` per seated language **in parallel**.
3. `LanguageResolver` picks the real language from recognizer confidence, Apple's on-device text classifier, and script (Hangul vs Latin vs Han).
4. The text lands on that speaker's side and is translated with Apple's on-device `Translation` framework for the other side.

If a seat picks a language that isn't downloaded yet, that half says so in its own language and offers a Download button. Downloads keep running in the background.

### Several phones, one conversation

For groups, each person can use their own phone. One phone taps the people button and shows a QR code (with a six-letter code underneath for typing); the others scan it. Each phone then listens only for its owner, in their language, tags their messages with the name set in Settings, and shows everyone's messages translated into its owner's language. When one voice reaches two phones, the quieter copy is hidden on every phone (`CrossTalk`).

To try it with the simulator, which can't recognize speech: launch the phone with `-debugHost`, read the code from its `link` log, then launch the simulator with `-debugJoin CODE -debugSay "some text"`. Two simulators on one Mac can't reach each other; use a phone and a simulator.

## Requirements

| | |
|---|---|
| Xcode | **26 or newer** (needs the iOS 26 SDK for `SpeechAnalyzer`) |
| iPhone | iOS 26, Apple Intelligence-class hardware recommended (developed on iPhone 16 Pro) |
| Tools | [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen` |

Speech recognition does not run in the Simulator. Test on a real device.

## First-time setup

1. **Update Xcode** to 26+ from the Mac App Store.
2. Generate the project: `xcodegen` (repo root). `Relay.xcodeproj` is generated, so don't commit or hand-edit it; edit `project.yml` and re-run.
3. **Signing:** create `Config/Local.xcconfig` (git-ignored) with your Team ID:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```
   Find the ID in Xcode → Settings → Accounts → your team, or at developer.apple.com → Membership.
4. iPhone: Settings → Privacy & Security → **Developer Mode** on.
5. Open `Relay.xcodeproj`, choose your iPhone, and press Run.
6. **While online**, the app opens **Offline setup**. Allow the microphone, then download each speech model and translation pack until the banner says **Ready offline**.
7. Turn on airplane mode and talk.

## Privacy and security

| What | How |
|---|---|
| Speech → text | On-device `SpeechAnalyzer`. Audio is never recorded to disk or sent anywhere. |
| Language detection | Optional on-device Whisper model ([WhisperKit](https://github.com/argmaxinc/WhisperKit), MIT) that tells the seated languages apart by sound and writes out what the speech models drop or only half catch, from a lone "oh" to a sentence heard as one word. Each utterance's audio stays in memory only. |
| Translation | On-device Apple Translation packs. |
| Microphone | Open only while the mic orb is on (orange dot = listening). Off whenever the app leaves the screen. |
| Saved conversations | Each file is sealed with **AES-256-GCM** (CryptoKit). The key lives in the Keychain as `WhenUnlockedThisDeviceOnly`: it never syncs to iCloud, never goes into backups, and can't be read while the phone is locked. |
| Files at rest | Written with `.completeFileProtection` and excluded from iCloud/computer backups. The app's sandbox keeps other apps out. |
| App switcher | The screen is covered whenever the app isn't frontmost. |
| Erase | Offline setup → *Erase all saved conversations* deletes the files **and the key** (crypto-shredding). |
| Shared conversations | Phones connect directly over Wi-Fi or Bluetooth (MultipeerConnectivity, `encryptionPreference = .required`); nothing goes through a server. Nearby devices see only a random ID that changes every launch, never a name. A guest gets in only by presenting the code the host shows, so someone nearby who hasn't seen the screen can't join. Names and messages travel only inside the encrypted session. Each phone keeps its own copy, sealed with its own key and deleted on its own schedule; leaving doesn't erase what others kept. |
| Camera | Used only to read the join code; nothing is recorded. |
| Network | Apple's speech and translation models download through system frameworks. The one network call of the app's own is the optional language-detection download (about 80 MB from Hugging Face `argmaxinc/whisperkit-coreml`), which sends no user data. One third-party package, WhisperKit, which has no analytics or telemetry. |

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
Relay/
  App/                      RelayApp (entry, privacy shield), AppModel (coordinator)
  App/ListeningController   open-mic orchestration: recognizers per language, resolution
  Services/                 MicrophoneStream, UtteranceRouter, TranscriptionSession, AppleTranslator,
                            ReadinessModel, ConversationStore, ConversationKeychain, PeerLink
  UI/                       Theme (palette, type, recipes), ConversationView, SeatPanel, SingleChatView,
                            ShareView, SetupView
```

## Adding a language

Add a case to `LanguageID` and fill in its `info` entry in `Packages/RelayCore/Sources/RelayCore/Language.swift`. That entry holds the speech locale, translation code and UI prompts. The setup screen checks real device support at runtime.

## Development

```sh
cd Packages/RelayCore && swift test   # core unit tests (run on the Mac, no simulator)
xcodegen                              # regenerate the Xcode project after editing project.yml
```

CI runs the core tests on every push and pull request.

## Roadmap

1. Tap-to-talk, two languages ✓
2. Hands-free: VAD segmentation, parallel transcribers, language resolver ✓
3. **Guest phones with names (MultipeerConnectivity)** ← current. Voice-based speaker separation was tried with SpeakerKit and dropped: it couldn't tell voices apart reliably.
4. 3+ languages
5. Accuracy upgrade: TranslateGemma 4B via llama.cpp refines Apple's draft
6. Polish: phrase cache, TTS with echo protection, history and export, formality settings
