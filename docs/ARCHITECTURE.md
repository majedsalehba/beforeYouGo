# Architecture

How the voice module is put together, and **why** — the reasoning matters more
than the structure, because the structure is a consequence of it.

Audience: anyone (human or AI) who has to change this code. If you only need to
*use* it, read [`INTEGRATION.md`](INTEGRATION.md) instead.

---

## 1. What this module does

It turns a tap on a button into a spoken conversation with an AI, and writes
that conversation down as it happens.

```
  user taps Start
        │
        ▼
  ask for the microphone          ──▶ denied?  show why, stop
        │
        ▼
  get a short-lived token          ──▶ failed?  show why, stop
        │
        ▼
  open a WebRTC peer connection    ──▶ failed?  show why, stop
        │     (audio both ways + a data channel for events)
        ▼
  send session configuration
        │
        ▼
  ┌─────────────────────────────────────────────┐
  │  live call                                  │
  │                                             │
  │  mic audio ───────────────▶ OpenAI          │
  │  speaker  ◀─────────────── OpenAI           │
  │  events   ◀─────────────── OpenAI           │
  │               │                             │
  │               ▼                             │
  │        normalise ─▶ transcript ─▶ UI        │
  │                          │                  │
  │                          └──▶ finished      │
  │                               lines ──▶ history layer
  └─────────────────────────────────────────────┘
```

**The module does not do speech recognition or speech synthesis.** The model is
natively speech-to-speech: it hears audio and emits audio. Text arrives
alongside the audio as captions. See [`REALTIME_API.md`](REALTIME_API.md) for
what that means in practice.

---

## 2. The two-layer split

```
lib/voice/
  beforeyougo_voice.dart     ← the only file anything outside should import
  src/
    core/      pure Dart. Zero `package:flutter` imports.
    flutter/   everything that needs Flutter, WebRTC, or a platform.
```

### Why `core/` has no Flutter imports

The bugs that actually hurt live in `core/`: assembling fragments into
sentences, deciding when a line is finished, sequencing permission → token →
connection, and getting the state machine right when something fails halfway.

Keeping that layer Flutter-free means it is testable without a device, an
emulator, or a widget tree — the whole conversation flow runs in about a second
against a scripted transport. It also means it can be checked with the Dart SDK
alone (~700 MB) rather than a full Flutter install, which is how most of this
code was verified. See [`TESTING.md`](TESTING.md#verifying-without-flutter).

**This is an invariant, not a preference.** If you add
`import 'package:flutter/...'` to anything in `core/`, you have broken it. Put
the code in `flutter/` instead.

The one exception is `package:http`, which is pure Dart and works everywhere.

### What lives where

| `core/` | |
|---|---|
| `voice_session.dart` | The state machine behind Start. Owns the order of operations. |
| `transcript_store.dart` | Fragments → finished lines. Two streams, see §4. |
| `transcript.dart` | `TranscriptEntry`, including JSON for the history layer. |
| `event_normalizer.dart` | Every event-name comparison in the module. See §5. |
| `realtime_events.dart` | The normalised event types everything downstream sees. |
| `session_config.dart` | Instructions and audio settings → `session.update` events. |
| `token_provider.dart` | Backend response → credentials. Tolerant parsing. |
| `dev_token_provider.dart` | Mints tokens directly. Local development only. |
| `realtime_transport.dart` | The transport interface + `RealtimeCredentials`. |
| `mock_transport.dart` | Scripted stand-in. See §6. |
| `connection_state.dart` | Lifecycle + in-call activity enums. |
| `voice_exceptions.dart` | Errors, each carrying a user-safe message. |

| `flutter/` | |
|---|---|
| `webrtc_transport.dart` | The real connection. The only file that knows WebRTC exists. |
| `microphone.dart` | Runtime permission, per platform. |
| `voice_session_controller.dart` | `ChangeNotifier` wrapper for widgets. Decides which backend to use. |
| `widgets/mic_button.dart` | Start / mute / push-to-talk. |
| `widgets/live_transcript_view.dart` | The on-screen chat. |
| `widgets/voice_audio_output.dart` | Makes the reply audible. Renders nothing. |
| `widgets/debug_event_log.dart` | Raw event inspector. Development only. |

---

## 3. Everything talks to an interface, never to OpenAI

`VoiceSession` never mentions WebRTC or HTTP. It holds a `RealtimeTransport`:

```dart
abstract class RealtimeTransport {
  Stream<Map<String, dynamic>> get events;
  Stream<TransportState> get stateChanges;
  Future<void> connect(RealtimeCredentials credentials);
  void send(Map<String, dynamic> event);
  Future<void> setMicrophoneEnabled(bool enabled);
  Future<void> close();
  Future<void> dispose();
}
```

Two implementations exist: `WebRtcRealtimeTransport` (real) and
`MockRealtimeTransport` (scripted). They are interchangeable, which is what
makes the conversation flow testable and the app demoable offline.

### The transport contract, which is easy to break

**`connect()` must not resolve until events can actually flow.** The WebRTC
implementation waits for the data channel to open before returning.

This matters because `VoiceSession` sends configuration immediately after
`connect()` returns. If `connect()` resolved as soon as the SDP exchange
finished — which is the obvious implementation — the configuration would be
sent into a channel that isn't open yet and silently vanish. The call would
work, the AI would ignore its instructions, and nothing would look wrong.

### A transport is single-use

`VoiceSession` takes a **factory**, not an instance:

```dart
VoiceSession(transportFactory: WebRtcRealtimeTransport.new)
```

A closed peer connection cannot be reopened, so Stop-then-Start needs a fresh
one. There is a test for this (`start after stop builds a fresh connection`)
because it is a tempting thing to "simplify" into a single instance.

---

## 4. The transcript has two audiences

`TranscriptStore` exposes two streams, and the distinction is the whole design:

```dart
Stream<List<TranscriptEntry>> get changes;        // every fragment
Stream<TranscriptEntry>       get finalizedTurns; // one per finished line
```

| | fires | consumer |
|---|---|---|
| `changes` | many times a second | the live chat |
| `finalizedTurns` | once per completed line | anything that **saves** |

Saving on `changes` would write dozens of partial rows per sentence. Rendering
from `finalizedTurns` would make the chat appear only after each turn ended,
losing the live feel.

Three behaviours worth knowing before you change this file:

- **The server's completed text replaces whatever the fragments accumulated.**
  Fragments can drop under load, and a half-written packing list is worse than
  none.
- **Completion is idempotent.** Completing the same line twice emits once, so
  the history layer never double-saves.
- **Silent turns are removed, not kept.** A turn that transcribes to nothing
  leaves no empty bubble in the chat.

---

## 5. Event names are compared in exactly one function

`RealtimeEventNormalizer.normalize()` is the only place in the module that
compares an event `type` string. Everything downstream switches on sealed
classes (`UserTranscriptDelta`, `AssistantTranscriptCompleted`, …).

**Why:** the API has renamed its transcript events between revisions —
`response.audio_transcript.delta` became
`response.output_audio_transcript.delta`. If those strings were spread across
the session logic, a rename would be a hunt through several files during a
demo. In one function it is a one-line fix, and the suffix fallbacks below
usually absorb it with no fix at all.

Three layers of defence:

1. **Exact names**, current and legacy.
2. **Shape fallbacks** — anything ending `.delta` that mentions
   `audio_transcript` is treated as an assistant fragment, and so on.
3. **`UnhandledEvent`** — unrecognised events are kept, not dropped, so the
   debug panel still shows them.

> **Ordering trap, with a test guarding it:** the string
> `input_audio_transcription` *contains* `audio_transcript` as a substring. The
> user-transcription branch must be tested first, or every user line would be
> attributed to the assistant. The test is
> `user transcription wins over the assistant branch`.

---

## 6. The mock is load-bearing, not a toy

`MockRealtimeTransport` replays a scripted conversation using the **same event
names** as the real service. It exists for three reasons, in order of how much
each one mattered:

1. **The conversation flow is testable** without mocking WebRTC. 24 of the 57
   tests drive it directly — the 19 session tests and the 5 widget tests.
2. **The UI can be built before the backend exists.** A fresh clone runs with
   no key, no server, and no setup.
3. **A demo survives bad wifi.** If the venue network dies, the app still runs
   end to end.

It is the **zero-configuration default** deliberately: with nothing configured,
the app uses the mock rather than prompting anyone to paste an API key in to
get started.

It is honest about itself — `isUsingMock` is exposed and the harness shows a
banner. **A mock that looks real is worse than no mock**, especially in front of
judges.

---

## 7. Which backend gets used

One decision, in `VoiceSessionController.forApp`, in this order:

| # | Condition | Result |
|---|---|---|
| 1 | `forceMock: true` | scripted mock |
| 2 | `backendSessionUrl`, or `BEFOREYOUGO_API_BASE` dart-define | the team backend mints the token — **the real path** |
| 3 | `OPENAI_API_KEY` dart-define | the app mints its own token — **local development only** |
| 4 | nothing | scripted mock |

Case 3 exists so the voice flow can be worked on before the backend route
exists. The key is read from a compile-time define with **no default and no
file**, so there is nothing in the repo to leak.

> This branch was missing once — `forApp` checked only for a backend URL, so a
> supplied key silently fell through to the mock while three documents claimed
> otherwise. It compiled, returned a working controller, and ran on scripted
> replies. That class of bug is why `test/widgets/controller_routing_test.dart`
> exists.

---

## 8. Security model

The app never holds a long-lived API key.

```
  app ──── POST /realtime/session ────▶ team backend
                                            │  (holds the real key)
                                            ▼
                                   POST /v1/realtime/client_secrets
                                            │
  app ◀─────── ephemeral token ─────────────┘
   │
   └── POST offer, Bearer <ephemeral> ──▶ /v1/realtime/calls
```

The token is short-lived and single-purpose, so a captured one is worth almost
nothing. An APK is a zip file — anything compiled into it is public.

Audio does **not** proxy through the backend. The app talks to OpenAI directly
once it has a token, which is what keeps latency low.

---

## 9. State: two enums, not one

```dart
enum VoiceConnectionState { idle, requestingPermission, fetchingToken,
                            connecting, connected, closing, closed, error }

enum ConversationActivity  { idle, userSpeaking, assistantThinking,
                             assistantSpeaking }
```

They change independently. The connection stays `connected` for the whole call
while the activity flips between listening and speaking. Merging them would
produce a combinatorial mess and force the UI to unpick it.

The mic button needs both: connection state decides whether Start is tappable,
activity drives the "Listening / Thinking / Speaking" caption.

Activity is driven by **server** events — the model's own voice-activity
detection — not by a local guess, so it reflects what the model actually heard.

---

## 10. Errors are messages, not stack traces

```dart
sealed class VoiceException {
  final String message;   // safe to show the user, verbatim
  final Object? cause;    // the server's actual explanation
}
```

A voice UI has nowhere to put a stack trace, so `message` *is* the error
handling — it goes straight on screen. `cause` carries the server's own
explanation for the developer, and `toString()` includes it.

> An earlier version left `cause` out of `toString()`. The SDP exchange would
> return 400, the screen said "The voice service rejected the connection
> (400)", and the server's explanation — carefully captured — went nowhere.

---

## 11. Decisions you might otherwise undo

Each of these looks like an oversight and is not:

| Looks wrong | Why it is that way |
|---|---|
| No `android/`, `ios/`, `web/` folders | They belong to the repo that owns the app shell. Committing duplicates creates merge conflicts. See [`PLATFORM_SETUP.md`](PLATFORM_SETUP.md). |
| A demo app in `lib/demo/` | It is a harness, not the Start screen. Deleted on merge, which is why it is quarantined. |
| `VoiceAudioOutput` renders a 1×1 box | A WebRTC audio track is silent on the web until attached to an element in the document. Zero-sized would risk it being dropped from the tree. |
| `session.update` sent as **two** events | It is all-or-nothing. Bundling instructions with audio settings means a rejected transcription model silently discards the instructions too. |
| Subscription cancels are not awaited | `cancel()` takes effect immediately and has no resource to wait on. Awaiting it wedged Stop forever under a test's fake clock. |
| The SDP offer is posted as **bytes** | Passing a String makes `http` rewrite the header to `application/sdp; charset=utf-8`. |
| `?model=` is not appended to the default endpoint | The model is fixed when the token is minted. The README invites the backend to echo `model` back, so appending it would break a helpful response. |
| `package:flutter/material.dart` despite deprecation | `material_ui` needs Flutter ≥ 3.47. Reasoning recorded in `analysis_options.yaml`. |
| Start clears the on-screen chat | A new journey is a new conversation, and the old one already reached the history layer. **This one is a product call, not a technical one** — see [`INTEGRATION.md`](INTEGRATION.md). |

---

## 12. What is verified, and what is not

Be precise about this; it changes what you should trust.

| | Status |
|---|---|
| Compiles (`flutter analyze`) | ✅ clean, Flutter 3.50.1 |
| 57 tests | ✅ all pass |
| Web build | ✅ builds |
| Conversation flow end to end | ✅ against the scripted transport |
| **Against a real API key** | ❌ **never run** |

The last row is the important one. The session-configuration field names
(`gpt-live-transcribe`, `semantic_vad`, the nesting under `session.audio.input`)
come from the published docs, which were internally inconsistent on this point,
and have only been exercised against the mock.

**First real run: watch the debug panel for `session.updated`.** An `error`
instead means the configuration was rejected. See
[`TROUBLESHOOTING.md`](TROUBLESHOOTING.md).
