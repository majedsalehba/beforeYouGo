# API reference

Every public symbol in the module. Import one file:

```dart
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
```

Nothing under `src/` should be imported directly — the barrel file is the
supported surface.

Jump to: [Controller](#voicesessioncontroller) ·
[Widgets](#widgets) · [Session](#voicesession) ·
[Transcript](#transcript) · [Config](#voicesessionconfig) ·
[Tokens](#token-providers) · [Transport](#transport) ·
[Events](#events) · [Errors](#errors) · [Microphone](#microphone)

---

## VoiceSessionController

`extends ChangeNotifier` — the widget-facing handle. Works with
`ListenableBuilder`, `provider`, or a bare `addListener`.

### Construction

```dart
factory VoiceSessionController.forApp({
  Uri? backendSessionUrl,
  VoiceSessionConfig? sessionConfig,
  Map<String, String> backendHeaders = const {},
  MicrophoneAccess microphone = const PlatformMicrophoneAccess(),
  bool forceMock = false,
})
```

The normal way to build one. Selects a backend — see
[Architecture §7](ARCHITECTURE.md#7-which-backend-gets-used) for the decision
order.

| Parameter | Purpose |
|---|---|
| `backendSessionUrl` | Full URL of the token route. Overrides the dart-define. |
| `sessionConfig` | Instructions and audio settings. `null` leaves the server's own configuration untouched. |
| `backendHeaders` | Extra headers, e.g. the app user's auth token. |
| `microphone` | Swap for `StubMicrophoneAccess()` in tests. |
| `forceMock` | Always use the scripted transport. |

```dart
VoiceSessionController({
  required VoiceSession session,
  bool isUsingMock = false,
})
```

Wraps a session you assembled yourself. Used by tests; prefer `forApp`.

### Reading state

| Member | Type | Notes |
|---|---|---|
| `connectionState` | `VoiceConnectionState` | Lifecycle. |
| `activity` | `ConversationActivity` | What's happening in-call. |
| `transcript` | `List<TranscriptEntry>` | Oldest first. Safe to hand to a `ListView`. |
| `hasTranscript` | `bool` | |
| `lastError` | `String?` | Already phrased for the user. |
| `isMicrophoneEnabled` | `bool` | |
| `isPushToTalk` | `bool` | True when the app ends each turn. |
| `isUsingMock` | `bool` | **Surface this in the UI.** |
| `recentEvents` | `List<Map<String, dynamic>>` | Last 60 raw events, newest last. |
| `remoteAudioStream` | `MediaStream?` | Used by `VoiceAudioOutput`. |
| `session` | `VoiceSession` | For anything not surfaced here. |
| `finalizedTurns` | `Stream<TranscriptEntry>` | **What a history layer should save.** |

### Actions

| Method | Notes |
|---|---|
| `Future<void> toggle()` | What the one big button does: start when idle, stop when live. |
| `Future<void> start()` | Ignored if a call is already starting or live. |
| `Future<void> stop()` | |
| `Future<void> setMicrophoneEnabled(bool)` | Mutes without ending the call. |
| `Future<void> toggleMicrophone()` | |
| `void commitTurn()` | Ends the turn and asks for a reply. Push-to-talk only. |
| `void sendText(String)` | Types into the conversation. Empty strings ignored. |
| `void dispose()` | Disposes the session too. Call from your `State.dispose`. |

### Static members

| Member | Value |
|---|---|
| `apiBaseFromEnvironment` | `String.fromEnvironment('BEFOREYOUGO_API_BASE')` |
| `sessionPath` | `'/realtime/session'` — appended to the base URL |
| `debugEventLimit` | `60` |

---

## Widgets

All four take `controller:`. Colours come from the ambient `Theme`, so they
inherit the app's design rather than imposing one.

### `VoiceStartButton`

```dart
VoiceStartButton({
  required VoiceSessionController controller,
  double size = 168,
  String idleLabel = 'Start',
})
```

The primary circular button. Shows a spinner while connecting, is **inert while
busy** so a double tap can't open a second microphone, and the ring pulses only
while a call is live — so motion on screen means the mic is really open.

### `MicrophoneMuteButton`

```dart
MicrophoneMuteButton({required VoiceSessionController controller})
```

Disabled unless a call is live.

### `PushToTalkButton`

```dart
PushToTalkButton({required VoiceSessionController controller})
```

Hold to talk, release to send. Only meaningful with
`TurnDetectionMode.disabled`.

### `LiveTranscriptView`

```dart
LiveTranscriptView({
  required VoiceSessionController controller,
  EdgeInsets padding = const EdgeInsets.all(16),
  Widget? emptyState,
})
```

The on-screen chat. Text is selectable so a packing list can be copied out.

**Sticks to the newest line only while the user is already at the bottom.** The
whole point of the feature is reading back what was said, so scrolling away to
re-read something stops the auto-scroll rather than yanking them forward.

### `VoiceAudioOutput`

```dart
VoiceAudioOutput({required VoiceSessionController controller})
```

**Required for the assistant to be audible.** Renders a 1×1 box.

A WebRTC audio track stays silent on the web until it is attached to an element
in the document. Leave this out and you get a connection that works perfectly
and plays nothing. Place it once, anywhere in the screen running a call:

```dart
Stack(children: [yourUi, VoiceAudioOutput(controller: controller)])
```

### `DebugEventLog`

```dart
DebugEventLog({required VoiceSessionController controller})
```

Development tool. Lists raw events with how the app classified each one, so an
`UnhandledEvent` where a transcript should be is immediately visible. Tap a row
for the full JSON. Keep it out of the shipped screen.

---

## VoiceSession

The state machine. Pure Dart — no Flutter import. Usually reached through the
controller.

```dart
VoiceSession({
  required RealtimeTokenProvider tokenProvider,
  required RealtimeTransport Function() transportFactory,
  VoiceSessionConfig? sessionConfig,
  Future<bool> Function()? ensureMicrophonePermission,
  DateTime Function()? clock,
})
```

`transportFactory` is a factory, not an instance: a closed connection cannot be
reopened, so Stop-then-Start needs a fresh one. `clock` is injectable for
deterministic timestamps in tests.

| Member | Notes |
|---|---|
| `transcript` | `TranscriptStore` — the live conversation. |
| `snapshots` | `Stream<VoiceSessionSnapshot>` — fires on any state change. |
| `rawEvents` | `Stream<Map<String, dynamic>>` — every event as received. |
| `snapshot` | Current state as one immutable value. |
| `connectionState`, `activity`, `isMicrophoneEnabled`, `lastError`, `isPushToTalk` | Individual accessors. |
| `transport` | `RealtimeTransport?` — the live transport, if any. |
| `start()`, `stop()`, `setMicrophoneEnabled()`, `toggleMicrophone()`, `commitTurn()`, `sendText()`, `dispose()` | As on the controller. |

`start()` runs: permission → token → connect → configure. Each stage sets
`connectionState`; any failure sets `error` with a user-safe `lastError` and
tears the transport down so a retry works.

> `start()` calls `transcript.clear()`. Stop-then-Start wipes the on-screen
> list. Anything already finished has reached `finalizedTurns`.

### `VoiceSessionSnapshot`

Immutable value with `connectionState`, `activity`, `isMicrophoneEnabled`,
`lastError`. Implements `==`/`hashCode`.

---

## Transcript

### `TranscriptEntry`

| Field | Type | Notes |
|---|---|---|
| `id` | `String` | The server's `item_id`. Stable for the line's life. |
| `speaker` | `TranscriptSpeaker` | `.user` or `.assistant`. |
| `text` | `String` | Grows while fragments arrive. |
| `isFinal` | `bool` | True once the server sent the completed text. |
| `failed` | `bool` | Transcription failed; `text` may be empty. |
| `createdAt`, `updatedAt` | `DateTime` | |
| `isStreaming` | `bool` | `!isFinal && !failed` — drives the typing indicator. |

`toJson()` / `TranscriptEntry.fromJson()` — the storage shape for a history
layer. Keep changes additive and both sides keep working. `copyWith()` and
value equality are provided.

### `TranscriptStore`

```dart
TranscriptStore({DateTime Function()? clock})
```

| Member | Notes |
|---|---|
| `entries` | `List<TranscriptEntry>`, oldest first, unmodifiable. |
| `changes` | `Stream<List<TranscriptEntry>>` — **every fragment.** Drives the chat. |
| `finalizedTurns` | `Stream<TranscriptEntry>` — **one per finished line.** Drives saving. |
| `isEmpty` | `bool` |
| `appendDelta({itemId, speaker, delta})` | Fragments after completion are ignored. |
| `complete({itemId, speaker, text})` | Server text replaces accumulated fragments. Idempotent. Empty text removes the line. |
| `markFailed({itemId})` | Flags the line; does **not** publish to `finalizedTurns`. |
| `clear()`, `dispose()` | |

---

## VoiceSessionConfig

Carries the assistant's instructions and the audio settings. **Every field is
optional; only what is set gets sent.**

```dart
const VoiceSessionConfig({
  String? instructions,
  String? voice,
  String? transcriptionModel,
  List<String>? transcriptionLanguages,
  TurnDetectionMode? turnDetection,
  double? vadThreshold,
  int? vadSilenceDurationMs,
  int? vadPrefixPaddingMs,
  List<Map<String, dynamic>>? tools,
  Map<String, dynamic>? extraSessionFields,
})

const VoiceSessionConfig.defaults({String? instructions})
```

`defaults` sets `transcriptionModel: transcribeLowLatency` and
`turnDetection: semanticVad`.

> **`transcriptionModel` is what makes the user's own words appear in the
> chat.** Leave it out and the app works perfectly while showing only the
> assistant's half of the conversation.

### Model constants

| Constant | Value | |
|---|---|---|
| `transcribeLowLatency` | `gpt-live-transcribe` | default |
| `transcribeAccurate` | `gpt-transcribe` | transcribes after the turn |
| `transcribeWhisper` | `gpt-realtime-whisper` | try first if the default is rejected |
| `realtimeModel` | `gpt-realtime-2.1` | the speech-to-speech model; set at mint time, not here |

### `TurnDetectionMode`

| Value | Behaviour |
|---|---|
| `semanticVad` | Server decides from meaning and silence. Most natural. |
| `serverVad` | Silence thresholds. Steadier in a noisy place. |
| `disabled` | The app ends each turn — push-to-talk. |

### Methods

| Member | Notes |
|---|---|
| `toSessionUpdateEvents()` | `List<Map<String, dynamic>>` — **two** events: instructions, then audio. Empty when `isEmpty`. |
| `isEmpty` | True when there is nothing to send. |
| `isPushToTalk` | |
| `copyWith(...)` | |

The split is deliberate: `session.update` is all-or-nothing, so bundling
instructions with audio settings means a rejected transcription model silently
discards the instructions too.

---

## Token providers

```dart
abstract class RealtimeTokenProvider {
  Future<RealtimeCredentials> fetchCredentials();
  void dispose() {}
}
```

### `BackendTokenProvider` — the real path

```dart
BackendTokenProvider({
  required Uri endpoint,
  Map<String, String> headers = const {},
  Map<String, dynamic>? requestBody,
  Uri? sdpUrlOverride,
  Duration timeout = const Duration(seconds: 15),
  http.Client? client,
})
```

POSTs to `endpoint` and parses the ephemeral secret out of the response.
**Parsing is deliberately loose** — see
[`INTEGRATION.md`](INTEGRATION.md#mubarak--backend-and-voice-sessions) for the
accepted shapes.

`static RealtimeCredentials parseCredentials(Map<String, dynamic> json, {Uri? sdpUrlOverride})`
is exposed so a backend response can be checked without running the app.

### `DevApiKeyTokenProvider` — local development only

```dart
DevApiKeyTokenProvider({String model = defaultModel, String? voice, http.Client? client})
```

Mints a token directly. Reads `String.fromEnvironment('OPENAI_API_KEY')` — **no
default, no file**, so nothing in the repo can leak. `isConfigured` is false
unless a key was passed at build time, in which case the app falls back to the
mock.

### `StaticTokenProvider`

```dart
const StaticTokenProvider(RealtimeCredentials credentials)
```

Returns what it was given. For tests and pasted tokens.

---

## Transport

### `RealtimeCredentials`

```dart
const RealtimeCredentials({
  required String clientSecret,
  Uri? sdpUrl,
  String? model,
  DateTime? expiresAt,
})
```

| Member | Notes |
|---|---|
| `clientSecret` | The ephemeral bearer token. |
| `sdpUrl` | Defaults to `defaultSdpUrl`. |
| `resolvedSdpUrl` | Adds `?model=` **only** when `sdpUrl` was explicitly overridden. |
| `isExpired` | |
| `defaultSdpUrl` | `https://api.openai.com/v1/realtime/calls` (static) |

`toString()` redacts the secret — these end up in logs.

### `RealtimeTransport`

See [Architecture §3](ARCHITECTURE.md#3-everything-talks-to-an-interface-never-to-openai)
for the contract. **`connect()` must not resolve until events can flow.**

### `TransportState`

`idle` · `connecting` · `open` · `closed` · `failed`

### `WebRtcRealtimeTransport`

```dart
WebRtcRealtimeTransport({
  List<Map<String, dynamic>> iceServers = const [{'urls': 'stun:stun.l.google.com:19302'}],
  Duration connectTimeout = const Duration(seconds: 20),
  Duration iceGatheringTimeout = const Duration(seconds: 3),
  http.Client? client,
})
```

The real connection. `eventChannelLabel` is `'oai-events'` — fixed by the API.
`remoteStream` is a `ValueNotifier<MediaStream?>` that `VoiceAudioOutput`
attaches to.

### `MockRealtimeTransport`

```dart
MockRealtimeTransport({
  List<MockTurn> script = defaultScript,
  Duration typingInterval = const Duration(milliseconds: 55),
  Duration thinkingDelay = const Duration(milliseconds: 700),
  Duration turnGap = const Duration(seconds: 2),
  Duration connectDelay = const Duration(milliseconds: 450),
  bool autoPlay = true,
})
```

Emits the same event names as the real service. With `autoPlay: false` a turn
plays only when `response.create` is sent. Honours mute mid-sentence.

`MockTurn({required String user, required String assistant})`.

---

## Events

`RealtimeEventNormalizer.normalize(Map<String, dynamic> raw)` → `RealtimeEvent`.
The only place event names are compared. Never throws.

`sealed class RealtimeEvent` — exhaustive `switch` works:

| Type | Payload |
|---|---|
| `SessionReady` | |
| `UserTranscriptDelta` | `itemId`, `delta` |
| `UserTranscriptCompleted` | `itemId`, `transcript` |
| `UserTranscriptFailed` | `itemId`, `message?` |
| `AssistantTranscriptDelta` | `itemId`, `delta` |
| `AssistantTranscriptCompleted` | `itemId`, `transcript` |
| `SpeechStarted` / `SpeechStopped` | |
| `ResponseStarted` / `ResponseCompleted` | |
| `RealtimeErrorEvent` | `message`, `code?` |
| `UnhandledEvent` | — kept, not dropped |

All carry `raw` (the original JSON) and `rawType` (the server's own string).

---

## Errors

`sealed class VoiceException` — `message` is safe to show the user verbatim;
`cause` holds the server's explanation and appears in `toString()`.

| Type | Raised when |
|---|---|
| `VoiceAuthException` | No token. Carries `statusCode`. |
| `VoiceTransportException` | The connection failed or dropped. |
| `MicrophonePermissionException` | Access denied. |

---

## Microphone

```dart
abstract class MicrophoneAccess {
  Future<bool> ensureGranted();
  Future<bool> isPermanentlyDenied();
  Future<void> openSettings();
}
```

- **`PlatformMicrophoneAccess()`** — real handling. Prompts only on Android and
  iOS; the browser prompts on `getUserMedia` and desktop on first capture, so
  asking through the plugin there either does nothing or throws.
- **`StubMicrophoneAccess({bool granted = true})`** — for tests.

---

## State enums

### `VoiceConnectionState`

`idle` · `requestingPermission` · `fetchingToken` · `connecting` · `connected` ·
`closing` · `closed` · `error`

Extension getters: `isLive`, `isStarting`, `canStart`, `isBusy`, `label`.

### `ConversationActivity`

`idle` · `userSpeaking` · `assistantThinking` · `assistantSpeaking`

Extension getters: `label`, `isAssistantTurn`. Driven by **server** events, so
it reflects what the model actually heard.
