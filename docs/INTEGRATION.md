# Integration guide

How to use this module, and the seam with each person's work.

**Who owns what.** This module owns the microphone, the connection, and the
transcript. It deliberately does **not** own the Start screen, the assistant's
wording, or where conversations are stored.

---

## The three-line version

```dart
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';

final controller = VoiceSessionController.forApp();  // build once, dispose with the screen

Stack(
  children: [
    Column(
      children: [
        Expanded(child: LiveTranscriptView(controller: controller)),
        VoiceStartButton(controller: controller),
        MicrophoneMuteButton(controller: controller),
      ],
    ),
    VoiceAudioOutput(controller: controller),  // required — see below
  ],
)
```

`VoiceSessionController` is a plain `ChangeNotifier`: use it with
`ListenableBuilder`, `provider`, or `addListener`.

### Three things that will cost you an evening if missed

1. **`VoiceAudioOutput` is not optional.** A WebRTC audio track is silent on the
   web until attached to an element in the document. Leave it out and the
   connection works perfectly and plays nothing.
2. **Dispose the controller** in your `State.dispose`. It owns the session,
   which owns the microphone.
3. **Build it once**, in `initState` or as a `late final` field — not in
   `build()`.

---

## Muath — Start screen and navigation

**This repo ships a harness, not a Start screen.** `lib/demo/` exists so the
voice flow can be run and debugged on its own; it is deleted on merge. Your
screen is the real one.

Use the widgets above. They take their colours from the ambient `Theme`, so
they inherit your design rather than imposing one. If you want a completely
different look, drive the controller directly — every widget is a thin wrapper
over the same public properties.

A reasonable screen needs:

| State | What to show |
|---|---|
| `connectionState.canStart` | The Start button |
| `connectionState.isStarting` | A spinner — `VoiceStartButton` does this already |
| `connectionState.isLive` | Stop + mute, and `activity.label` as a caption |
| `lastError != null` | The message, verbatim — it is already user-facing |
| `isUsingMock` | **Say so.** A mock that looks real is worse than no mock. |

---

## Mubarak — backend and voice sessions

### The one route

```
POST  {BEFOREYOUGO_API_BASE}/realtime/session
```

Respond with JSON containing the ephemeral secret. **The parser is deliberately
loose** — all of these work, so your shape doesn't have to match an exact
schema:

```jsonc
{ "value": "ek_..." }                                              // raw passthrough
{ "client_secret": { "value": "ek_...", "expires_at": 1764000000 } }
{ "token": "ek_..." }                                              // flat
```

Optional fields, used when present:

| Field | Effect |
|---|---|
| `expires_at` | Unix seconds or ISO-8601. |
| `sdp_url` | Routes the SDP exchange through a proxy. |
| `model` | Informational only — the model is fixed when you mint the token. |

### What your route does server-side

```http
POST https://api.openai.com/v1/realtime/client_secrets
Authorization: Bearer <YOUR API KEY>
Content-Type: application/json

{ "session": { "type": "realtime", "model": "gpt-realtime-2.1" } }
```

Return the `value` to the app. **The real key never leaves your server.**

After that the app posts its WebRTC offer straight to
`https://api.openai.com/v1/realtime/calls` using the ephemeral secret — **audio
does not proxy through you**, which is what keeps latency low.

### Two things to agree with me

- **The model string.** You set it at mint time. I also default
  `VoiceSessionConfig.realtimeModel` to `gpt-realtime-2.1` for the local dev
  path. Make sure we match.
- **Whether you bake the session config in.** See Faisal below — either place
  works, but we should know which.

If the route name differs, change `VoiceSessionController.sessionPath` or pass
`backendSessionUrl`. One line either way.

### Checking your response without running the app

```dart
final creds = BackendTokenProvider.parseCredentials(yourJsonAsMap);
print(creds.clientSecret);   // throws VoiceAuthException if it can't find one
```

---

## Faisal — AI instructions, follow-ups and checklists

Your instructions, follow-up questions and tool definitions go in
`VoiceSessionConfig`. I pass them through; I don't write them.

### Both configuration paths work — pick either

There are two legitimate places session configuration can be applied, and we
never settled which. **Both are supported, so neither of us waits.**

```dart
// Option A — you give me a config; I send it as session.update on connect.
VoiceSessionController.forApp(
  sessionConfig: VoiceSessionConfig(
    instructions: yourInstructions,
    tools: yourTools,
    transcriptionModel: VoiceSessionConfig.transcribeLowLatency,
    turnDetection: TurnDetectionMode.semanticVad,
  ),
);

// Option B — Mubarak bakes it in at mint time. Pass nothing and I leave the
// server's configuration completely untouched.
VoiceSessionController.forApp();
```

### Two things worth knowing if you take option A

- **Your instructions and the audio settings go out as two separate
  `session.update` events**, not one. A `session.update` is all-or-nothing, so
  bundling them means a transcription model the server dislikes would silently
  discard your instructions as well — the call would still work, just generic.
  Split, they fail independently.
- **On the first run against a real key, check the debug panel for
  `session.updated`.** If an `error` arrives instead, that half was rejected.
  See [`REALTIME_API.md §7`](REALTIME_API.md#7-confidence) — this is the one
  thing I could not verify without a key.

### The placeholder prompt

`lib/demo/voice_demo_app.dart` contains a `_fallbackInstructions` string so the
harness has something coherent to say. **Replace it with yours; don't merge with
it.** It is scaffolding.

### Tools

`tools` is passed through verbatim as the `tools` array. Tool *calls* arriving
back currently normalise to `UnhandledEvent` — they are visible in the debug
panel but not acted on. If you need tool calling wired up, tell me and I'll add
the event types; it is a contained change to `event_normalizer.dart` and
`voice_session.dart`.

---

## Barhesh — database, history and saved checklists

### Listen to finished lines, not fragments

```dart
controller.finalizedTurns.listen((entry) {
  firestore.collection('messages').add(entry.toJson());
});
```

`finalizedTurns` fires **once per completed line**. The live chat updates many
times a second as words stream in; saving on that would write dozens of partial
rows per sentence.

| Guarantee | Meaning for you |
|---|---|
| Idempotent | A line is never published twice. No dedup needed. |
| Final text only | `isFinal` is always true. |
| Silence skipped | Turns that transcribe to nothing never arrive. |
| Failed turns skipped | Nothing untrustworthy is published. |

### The storage shape

```jsonc
{
  "id": "item_7",                          // the server's item_id
  "speaker": "assistant",                  // or "user"
  "text": "Pack water and sunscreen.",
  "isFinal": true,
  "failed": false,
  "createdAt": "2026-11-23T18:42:10.123Z",
  "updatedAt": "2026-11-23T18:42:12.456Z"
}
```

`TranscriptEntry.fromJson()` reads it back for your history screens. Keep
changes additive and both sides keep working.

### One behaviour to confirm with the team

**Starting a new call clears the on-screen list.** A new journey is a new
conversation, and anything from the previous one has already reached you. If
the team would rather the list carried over, remove the `transcript.clear()` in
`VoiceSession.start()` — one line, but it is a product call, not mine.

---

## Majed — integration, APK and demo

[`PLATFORM_SETUP.md`](PLATFORM_SETUP.md) has every platform edit,
copy-pasteable, with a way to tell each one actually landed.

**The Android manifest is the one that bites.** A missing `RECORD_AUDIO` gives
you a build that installs, launches, and then fails the moment someone taps
Start in front of an audience.

### A demo that cannot fail

Run with no `--dart-define` at all. The conversation is scripted end to end — no
key, no backend, no network. The harness shows a banner saying so.

### Merging into the team repo

The module is self-contained under `lib/voice/`:

1. Copy `lib/voice/` into the app's `lib/`.
2. Merge three dependencies from `pubspec.yaml`: `flutter_webrtc`,
   `permission_handler`, `http`.
3. Apply [`PLATFORM_SETUP.md`](PLATFORM_SETUP.md).
4. Copy `test/` across; `flutter test` should stay green.
5. **Do not copy `lib/demo/` or `lib/main.dart`** — they are the harness.

Nothing in `lib/voice/` imports anything outside itself except those three
packages, so there is no hidden coupling.

```bash
git remote add team git@github.com:<org>/<repo>.git
git fetch team
git rebase team/main
git push -u team feature/voice-kassem
```

---

## Running it

```bash
flutter pub get
flutter run                  # scripted mock — no key, no backend, no setup
flutter run -d chrome        # works in the browser too
```

Against the real service:

```bash
flutter run --dart-define=BEFOREYOUGO_API_BASE=https://your-backend.example.com
```

Local development before the backend exists:

```bash
flutter run --dart-define=OPENAI_API_KEY=sk-...
```

That last one needs a key with Realtime access and credit on it — realtime audio
is billed per minute. The key is read from the define only: no default, no file,
nothing in the repo to leak.

VS Code users: three launch configurations are in `.vscode/launch.json`. The key
one prompts per run rather than storing anything.
