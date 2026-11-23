# BeforeYouGo — voice chat, microphone controls and live transcript

My part of the BeforeYouGo hackathon project. **Mohammed Kassem.**

The app is one button. You tap Start, say where you are going and why, and the
assistant tells you what you need to take — out loud, and written down, so you
don't have to ask it twice. This repo is the part that listens and speaks: the
microphone, the live connection to the realtime voice service, and the
transcript that the rest of the app reads from.

Runs with **no API key, no backend and no setup** — see below.

---

## Quick start

```bash
flutter pub get
flutter run            # mock replies, no key needed
flutter run -d chrome  # works in the browser too
```

With no configuration the module talks to a scripted mock that emits the same
events as the real service. That means the UI can be built and reviewed before
the backend exists, and there is still something to demo if the venue wifi
dies. The harness shows a banner whenever replies are scripted — a mock that
looks real is worse than no mock.

Against the real service:

```bash
flutter run --dart-define=BEFOREYOUGO_API_BASE=https://your-backend.example.com
```

Before building for a device, do the one-time platform setup in
[`docs/PLATFORM_SETUP.md`](docs/PLATFORM_SETUP.md) — mainly `RECORD_AUDIO` in
the Android manifest. Without it the APK installs and launches fine and then
fails the moment someone taps Start.

---

## Using it from a screen

The whole module is behind one import, and a screen needs three lines:

```dart
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';

final controller = VoiceSessionController.forApp();   // build once, dispose with the screen

Stack(
  children: [
    Column(
      children: [
        Expanded(child: LiveTranscriptView(controller: controller)),
        VoiceStartButton(controller: controller),
        MicrophoneMuteButton(controller: controller),
      ],
    ),
    VoiceAudioOutput(controller: controller),  // required, see below
  ],
)
```

`VoiceSessionController` is a plain `ChangeNotifier`, so it works with
`ListenableBuilder`, `provider`, or a bare `addListener` — whatever the app
ends up using.

> **`VoiceAudioOutput` is not optional.** A WebRTC audio track stays silent on
> the web until it is attached to an element in the document. Leave it out and
> you get a connection that works perfectly and plays nothing, which is a
> miserable thing to debug at 2am.

The widgets take their colours from the ambient `Theme`, so they inherit the
app's design instead of imposing one.

---

## How this fits with everyone else's work

I own the microphone, the connection and the transcript. I deliberately do
**not** own the Start screen, the assistant's wording, or where conversations
are stored. Here is the seam with each of those.

### Muath — Start screen and navigation

This repo ships a demo harness in `lib/demo/`, **not** a Start screen. It is
there so the voice flow can be run and debugged on its own. Your screen is the
real one: drive `VoiceSessionController` from it and use the widgets above.
`lib/demo/` and `lib/main.dart` get deleted on merge, so there is nothing to
conflict over.

### Mubarak — backend and voice sessions

I need one route: **mint a short-lived token for a call.** The app never holds
an API key.

```
POST  {BEFOREYOUGO_API_BASE}/realtime/session
```

Respond with JSON containing the ephemeral secret. **The parser is
deliberately loose** — all of these work, so your response shape doesn't have
to match mine exactly:

```jsonc
{ "value": "ek_..." }                                  // raw passthrough
{ "client_secret": { "value": "ek_...", "expires_at": 1764000000 } }
{ "token": "ek_..." }                                  // flat
```

Optional fields, used when present: `expires_at` (unix seconds or ISO-8601),
`sdp_url` if you want the SDP exchange routed through a proxy, and `model`
(informational — the model is fixed when you mint the token, so returning it
is safe but changes nothing).

Server-side, that route mints the secret by calling
`POST https://api.openai.com/v1/realtime/client_secrets`. The app then POSTs
its WebRTC offer straight to `https://api.openai.com/v1/realtime/calls` with
the ephemeral secret as the bearer token — audio does **not** proxy through
you, which is what keeps latency low.

If the route name differs, change `VoiceSessionController.sessionPath` or pass
`backendSessionUrl` — it is one line either way.

### Faisal — AI instructions, follow-ups and checklists

Your instructions, follow-up questions and tool definitions go in
`VoiceSessionConfig`. I pass them through; I don't write them.

There are two legitimate places session configuration can be applied, and we
never settled which: **baked into the token** Mubarak mints, or sent as a
`session.update` from the app on connect. **Both work, so neither of us has to
wait.**

```dart
// Option A — you give me a config, I send it as session.update on connect.
VoiceSessionController.forApp(
  sessionConfig: VoiceSessionConfig(
    instructions: yourInstructions,
    tools: yourTools,
    transcriptionModel: 'gpt-live-transcribe',
    turnDetection: TurnDetectionMode.semanticVad,
  ),
);

// Option B — Mubarak bakes it in at mint time. Pass nothing and I leave the
// server's configuration completely untouched.
VoiceSessionController.forApp();
```

Pick whichever suits you; the module doesn't care. The placeholder prompt in
`lib/demo/voice_demo_app.dart` is scaffolding so the harness has something
coherent to say — **replace it with yours, don't merge with it.**

Two things worth knowing if you take option A:

- Your instructions and the audio settings go out as **two separate
  `session.update` events**, not one. A `session.update` is all-or-nothing, so
  bundling them means a transcription model the server dislikes would silently
  discard your instructions as well — the call would still work, just generic,
  which is a horrible thing to debug. Split, they fail independently.
- **On the first run against a real key, check the debug panel for a
  `session.updated` event.** If an `error` arrives instead, the configuration
  was rejected and the relevant half did not apply. I picked
  `gpt-live-transcribe` and `semantic_vad` from the docs but have only
  exercised them against the mock, so this is the one thing I could not verify
  without a key.

One thing worth knowing: a speech-to-speech session will happily talk without
ever transcribing the *user*, and then the chat shows only half the
conversation. `transcriptionModel` is what switches that on, and it is set in
`VoiceSessionConfig.defaults`.

### Barhesh — database, history and saved checklists

Listen to completed lines, not deltas:

```dart
controller.finalizedTurns.listen((entry) {
  firestore.collection('messages').add(entry.toJson());
});
```

`finalizedTurns` fires **once per completed line**. The live chat updates many
times a second as words stream in; saving on that would write dozens of
partial rows per sentence. Completion is also idempotent, so a line is never
published twice.

Note that **starting a new call clears the on-screen list.** A new journey
starts a new conversation, and anything from the previous one has already
reached you through `finalizedTurns`. If the team would rather the list carried
over between calls, remove the `transcript.clear()` in `VoiceSession.start()` —
it is one line, but it is a product call, not mine.

`TranscriptEntry.toJson()` / `fromJson()` give you the storage shape —
`id`, `speaker`, `text`, `isFinal`, `failed`, `createdAt`, `updatedAt`. Keep
changes additive and both sides keep working.

### Majed — integration, APK and demo

[`docs/PLATFORM_SETUP.md`](docs/PLATFORM_SETUP.md) has every platform edit,
copy-pasteable, with a note on how to tell each one actually landed. The
Android manifest is the one that bites.

For a guaranteed-working demo with no network, run with no `--dart-define` at
all and the conversation is scripted end to end.

---

## Merging into the team repo

Work lives on the `feature/voice-kassem` branch. Once the shared repo exists:

```bash
git remote add team git@github.com:<org>/<repo>.git
git fetch team
git rebase team/main                 # replay my commits on top of theirs
git push -u team feature/voice-kassem
```

Then open a pull request. Rebasing rather than merging keeps the history as a
clean run of my commits instead of burying them under a merge bubble, which
matters here because the commits are the record of who built what.

The module is self-contained under `lib/voice/`:

1. Copy `lib/voice/` into the app's `lib/`.
2. Merge the three dependencies from `pubspec.yaml` — `flutter_webrtc`,
   `permission_handler`, `http`.
3. Apply [`docs/PLATFORM_SETUP.md`](docs/PLATFORM_SETUP.md).
4. Copy `test/` across; `flutter test` should stay green.
5. Don't copy `lib/demo/` or `lib/main.dart` — they are the harness.

Nothing in `lib/voice/` imports anything outside itself except the three
packages above, so there is no hidden coupling to untangle.

---

## How it is put together

```
lib/voice/
  beforeyougo_voice.dart        the whole public API — import only this
  src/
    core/                       pure Dart, no Flutter imports at all
      voice_session.dart        the state machine behind the Start button
      event_normalizer.dart     every event-name comparison, in one place
      transcript_store.dart     delta accumulation + the finalized-turn stream
      transcript.dart           TranscriptEntry, incl. json for history
      session_config.dart       Faisal's instructions -> session.update
      token_provider.dart       Mubarak's endpoint -> ephemeral credentials
      realtime_transport.dart   the interface the session talks to
      mock_transport.dart       scripted stand-in, same events as the real one
      connection_state.dart     lifecycle + in-call activity
    flutter/
      webrtc_transport.dart     the real connection
      microphone.dart           runtime permission, per platform
      voice_session_controller.dart   ChangeNotifier for widgets
      widgets/                  start button, transcript, audio sink, debug log
```

Two decisions explain most of the structure:

**`core/` has no Flutter imports.** The conversation flow — event parsing,
transcript assembly, the state machine — is where the real bugs live, and
keeping it Flutter-free means it is testable without a device or a widget
tree. The whole suite runs against a scripted transport in about a second.

**Event names are compared in exactly one function.** The realtime API has
renamed its transcript events between revisions
(`response.audio_transcript.delta` became
`response.output_audio_transcript.delta`). Pinning names across several files
would mean hunting them down mid-demo; in one function a rename is a one-line
fix, and the suffix fallbacks usually absorb it with no fix at all.
Unrecognised events become `UnhandledEvent` rather than being dropped, so the
debug panel still shows them.

---

## Tests

```bash
flutter test
```

57 tests, all green.

**44 cover the conversation end to end** against the scripted transport:
transcript ordering and finalisation, the hand-off to the history layer,
denied microphone permission, backend failure, retry after an error, restart
after Stop, mute, both session-configuration paths, and the event-name
fallbacks.

**5 cover the widgets**: the Start button's label and its inert state while
connecting, the empty prompt, both speakers appearing in the chat, and that
muting does not end the call.

**8 cover the wiring** — which backend `forApp` selects, the SDP endpoint, and
that credentials never print the secret. That last group exists because a
mis-wired branch is the failure that hides best: it compiles, it returns a
working controller, and it quietly runs on scripted replies.

If you add widget tests of your own, note that they run on a fake clock —
`await controller.start()` waits on a timer nothing is advancing and will hang.
Leave the call running and pump the clock instead; `_advance` in
`test/widgets/voice_widgets_test.dart` shows the pattern.

---

## When something doesn't work

| What you see | Almost always |
| --- | --- |
| Connected, audio plays, chat stays empty | Transcription isn't enabled — set `transcriptionModel`. Or an event was renamed: open the debug panel and look for `UnhandledEvent`. |
| Connected, nothing audible, **web** | `VoiceAudioOutput` isn't in the widget tree. |
| Permission dialog never appears, **Android** | `RECORD_AUDIO` missing from the manifest. |
| App dies on Start, **iOS** | `NSMicrophoneUsageDescription` missing from `Info.plist`. |
| No microphone on a `http://192.168.x.x` build | `getUserMedia` needs a secure context. Use `localhost` or real HTTPS. |
| Assistant interrupts itself | Echo cancellation off, or the mic is hearing the speaker. Headphones confirm it in two seconds. |
| "The server refused to start a voice session (401)" | The backend's own API key, not the app's. The app never holds one. |
| Replies are generic and ignore the instructions | A `session.update` was rejected. Look for `error` instead of `session.updated` in the debug panel. |
| The SDP exchange returns 400 with no clear reason | Check the exact `Content-Type` reaching the service. Error detail is included in the exception's `cause`. |
