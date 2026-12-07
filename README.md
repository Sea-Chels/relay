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
| Speaker tags | Optional on-device [SpeakerKit](https://github.com/argmaxinc/argmax-oss-swift) (MIT) running [pyannote](https://huggingface.co/argmaxinc/speakerkit-coreml) models (CC BY 4.0) that tell voices apart. To do that it keeps the last two minutes of the conversation's speech **in memory only**: never written to disk, logged or sent, and dropped when the conversation ends or the app closes. Saved conversations keep only a speaker number per message. |
| Translation | On-device Apple Translation packs. |
| Microphone | Open only while the mic orb is on (orange dot = listening). Off whenever the app leaves the screen. |
| Saved conversations | Each file is sealed with **AES-256-GCM** (CryptoKit). The key lives in the Keychain as `WhenUnlockedThisDeviceOnly`: it never syncs to iCloud, never goes into backups, and can't be read while the phone is locked. |
| Files at rest | Written with `.completeFileProtection` and excluded from iCloud/computer backups. The app's sandbox keeps other apps out. |
| App switcher | The screen is covered whenever the app isn't frontmost. |
| Erase | Offline setup → *Erase all saved conversations* deletes the files **and the key** (crypto-shredding). |
| Network | Apple's speech and translation models download through system frameworks. The app's own network calls are the two optional model downloads from Hugging Face (language detection, about 80 MB from `argmaxinc/whisperkit-coreml`; speaker tags, about 11 MB from `argmaxinc/speakerkit-coreml`), which send no user data. One third-party package, Argmax's open-source SDK (WhisperKit and SpeakerKit), which has no analytics or telemetry. |

When guest phones arrive (Phase 4), the peer link will use MultipeerConnectivity with `encryptionPreference = .required`.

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
Relay/
  App/                      RelayApp (entry, privacy shield), AppModel (coordinator)
  App/ListeningController   open-mic orchestration: recognizers per language, resolution
  Services/                 MicrophoneStream, UtteranceRouter, TranscriptionSession, AppleTranslator,
                            ReadinessModel, ConversationStore, ConversationKeychain
  UI/                       Theme (palette, type, recipes), ConversationView, SeatPanel, SetupView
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
2. **Hands-free: VAD segmentation, parallel transcribers, language resolver** ← current
3. Speaker separation (FluidAudio diarization and enrollment)
4. 3+ languages and guest phones (MultipeerConnectivity)
5. Accuracy upgrade: TranslateGemma 4B via llama.cpp refines Apple's draft
6. Polish: phrase cache, TTS with echo protection, history and export, formality settings
