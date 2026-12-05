# BeforeYouGo — voice chat, microphone controls and live transcript

My part of the BeforeYouGo hackathon project. **Mohammed Kassem.**

The app is one button. You tap Start, say where you are going and why, and the
assistant tells you what you need to take — out loud, and written down, so you
don't have to ask it twice. This repo is the part that listens and speaks: the
microphone, the live connection to the AI, and the transcript the rest of the
app reads from.

**Runs with no API key, no backend and no setup.**

```bash
flutter pub get
flutter run            # scripted replies — nothing to configure
flutter run -d chrome  # works in the browser too
```

---

## Documentation

| | |
|---|---|
| **[Integration guide](docs/INTEGRATION.md)** | **Using this from a screen, and the seam with each teammate's work.** Start here if you just want it working. |
| [History module](docs/HISTORY_MODULE.md) | Saved conversations, packing checklists, Firebase setup and testing. |
| [Architecture](docs/ARCHITECTURE.md) | How it fits together and why. Start here if you need to change it. |
| [API reference](docs/API_REFERENCE.md) | Every public class, method and property. |
| [Realtime API](docs/REALTIME_API.md) | What goes over the wire, and what is unverified. |
| [Platform setup](docs/PLATFORM_SETUP.md) | Android / iOS / web / macOS edits. **Needed before any device build.** |
| [Testing](docs/TESTING.md) | Test layout, and the fake-clock trap. |
| [Troubleshooting](docs/TROUBLESHOOTING.md) | Symptom → cause → fix. |
| [Glossary](docs/GLOSSARY.md) | SDP, ICE, VAD, delta, ephemeral token… |
| [CLAUDE.md](CLAUDE.md) | Orientation for AI agents working in this repo. |

---

## Using it

```dart
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';

final controller = VoiceSessionController.forApp();

Stack(
  children: [
    Column(
      children: [
        Expanded(child: LiveTranscriptView(controller: controller)),
        VoiceStartButton(controller: controller),
        MicrophoneMuteButton(controller: controller),
      ],
    ),
    VoiceAudioOutput(controller: controller),  // required for audio on the web
  ],
)
```

Saving the conversation:

```dart
controller.finalizedTurns.listen(saveToHistory);  // completed lines only
```

Against the real service:

```bash
flutter run --dart-define=BEFOREYOUGO_API_BASE=https://your-backend.example.com
```

Details and the per-person contracts: **[Integration
guide](docs/INTEGRATION.md)**.

---

## What I own, and what I don't

I own the microphone, the connection and the transcript. I deliberately do not
own the Start screen, the assistant's wording, or where conversations are
stored.

| Person | Seam |
|---|---|
| **Muath** — Start screen | I ship reusable widgets and a harness, not a screen. [→](docs/INTEGRATION.md#muath--start-screen-and-navigation) |
| **Mubarak** — backend | One route: `POST /realtime/session`, returning an ephemeral token. The parser accepts several response shapes. [→](docs/INTEGRATION.md#mubarak--backend-and-voice-sessions) |
| **Faisal** — AI instructions | Go in `VoiceSessionConfig`. Both configuration paths are supported, so neither of us waits. [→](docs/INTEGRATION.md#faisal--ai-instructions-follow-ups-and-checklists) |
| **Barhesh** — history | Listen to `finalizedTurns`, not the live stream. [→](docs/INTEGRATION.md#barhesh--database-history-and-saved-checklists) |
| **Majed** — APK and demo | [Platform setup](docs/PLATFORM_SETUP.md); the Android manifest is the one that bites. [→](docs/INTEGRATION.md#majed--integration-apk-and-demo) |

---

## Layout

```
lib/voice/                    the deliverable — self-contained
  beforeyougo_voice.dart      the only file to import
  src/core/                   pure Dart, no Flutter imports, fully tested
  src/flutter/                WebRTC, permissions, widgets
lib/demo/                     standalone harness — deleted on merge
test/                         57 tests
docs/                         the table above
```

Two decisions explain most of it: **`core/` has no Flutter imports**, so the
logic that actually breaks is testable without a device; and **event names are
compared in exactly one function**, so an API rename is a one-line fix rather
than a hunt during a demo. [Architecture](docs/ARCHITECTURE.md) has the rest.

---

## Status

| | |
|---|---|
| `flutter analyze` | ✅ clean (Flutter 3.50.1) |
| `flutter test` | ✅ 57 / 57 |
| Web build | ✅ builds |
| Conversation flow end to end | ✅ against the scripted transport |
| **Against a real API key** | ❌ **never run** |

That last row is deliberate and worth reading honestly: the logic is tested,
the protocol is not. On the first real run, open the debug panel (bug icon) and
check that **`session.updated`** arrives after connecting — an `error` instead
means the configuration was rejected. Confidence per claim:
[Realtime API §7](docs/REALTIME_API.md#7-confidence).

---

## Merging into the team repo

Work is on `feature/voice-kassem`. Copy `lib/voice/` and `test/`, merge the
three dependencies, apply the platform setup, and leave `lib/demo/` and
`lib/main.dart` behind — they are the harness. Full steps:
[Integration guide](docs/INTEGRATION.md#merging-into-the-team-repo).
