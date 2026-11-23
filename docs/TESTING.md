# Testing

```bash
flutter test          # all 57
flutter analyze       # must be clean
```

---

## Layout

| File | Count | Covers |
|---|---|---|
| `test/core/event_normalizer_test.dart` | 13 | Event-name mapping, legacy names, rename fallbacks, malformed payloads |
| `test/core/transcript_store_test.dart` | 12 | Fragment accumulation, finalisation, the history hand-off, JSON round trip |
| `test/core/voice_session_test.dart` | 19 | The conversation flow end to end |
| `test/widgets/voice_widgets_test.dart` | 5 | Button labels, inert-while-connecting, the chat, mute |
| `test/widgets/controller_routing_test.dart` | 8 | Which backend `forApp` picks, SDP endpoint, secret redaction |

The `core/` tests need no device, emulator, or widget tree — they run against
`MockRealtimeTransport` in about a second.

---

## Why `controller_routing_test.dart` exists

It looks like it tests trivia. It exists because of a bug that shipped:
`forApp` checked only for a backend URL, so `--dart-define=OPENAI_API_KEY`
silently fell through to the scripted mock while three documents claimed it
worked.

**That class of bug is invisible.** It compiles, returns a working controller,
and runs happily on scripted replies. Nothing throws. Nothing looks wrong. If
you add a branch to `forApp`, add a test here.

---

## The fake clock — read this before writing a widget test

`testWidgets` runs on a **fake clock**. A `Future.delayed` inside the session
fires only while the test pumps. So this hangs forever:

```dart
await controller.start();          // ✗ waits on a timer nothing is advancing
```

Leave the call running and drive the clock instead:

```dart
unawaited(controller.start());     // ✓
await _advance(tester, steps: 6);
```

`_advance` is in `voice_widgets_test.dart`:

```dart
Future<void> _advance(WidgetTester tester, {int steps = 40}) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 5));
  }
}
```

### Never use `pumpAndSettle` here

`VoiceStartButton` pulses while a call is live, so the tree **never settles**
and `pumpAndSettle` times out. Use explicit `pump(Duration)` calls.

### Teardown takes several async hops

Stop runs through teardown → a broadcast snapshot → a rebuild. Two `pump()`
calls are not enough; use `_advance`. Assert the state, not just the rendered
text, so a failure says *what* went wrong:

```dart
expect(controller.connectionState, VoiceConnectionState.closed);
expect(find.text('Start'), findsOneWidget);
```

> This is not a quirk of the tests — it found a real bug. Teardown used to
> `await` `StreamSubscription.cancel()`, whose future is not guaranteed to
> complete. Under the fake clock it never did, wedging the session in `closing`
> forever. The fix was to stop awaiting it.

---

## Writing a session test

Use a fast mock and poll for a condition rather than guessing at timings:

```dart
MockRealtimeTransport _fastMock({bool autoPlay = true}) => MockRealtimeTransport(
      script: const [MockTurn(user: 'Desert trip', assistant: 'Take water')],
      typingInterval: const Duration(milliseconds: 1),
      thinkingDelay: const Duration(milliseconds: 1),
      turnGap: const Duration(milliseconds: 1),
      connectDelay: const Duration(milliseconds: 1),
      autoPlay: autoPlay,
    );

final session = VoiceSession(
  tokenProvider: const StaticTokenProvider(
    RealtimeCredentials(clientSecret: 'ek_test'),
  ),
  transportFactory: _fastMock,
);
addTearDown(session.dispose);

await session.start();
await _until(() => session.transcript.entries.length >= 2);
```

**Use `autoPlay: false` whenever the assertion races the script.** The mute test
originally used the auto-playing mock and was flaky: the scripted turn had
already streamed before `setMicrophoneEnabled(false)` landed. With `autoPlay:
false` the turn starts only on `commitTurn()`, which is deterministic.

Other helpers in the suite:

- `_RecordingTransport` — records what the session sends, for asserting on
  configuration.
- `_FailingTokenProvider` — fails the way a backend outage does.
- `_fakeClock()` — advances a second per read, so timestamps are deterministic
  but ordered.
- `StubMicrophoneAccess(granted: false)` — a denied microphone.

---

## Verifying without Flutter

The `core/` layer has no Flutter imports, so the Dart SDK alone (~700 MB,
versus ~2.3 GB) can analyze and test it. Copy `lib/voice/src/core/*.dart` and
`test/core/*.dart` into a scratch package:

```yaml
# pubspec.yaml
name: corecheck
environment: {sdk: ">=3.6.0 <4.0.0"}
dependencies: {http: ^1.6.0}
dev_dependencies: {test: ^1.25.0, lints: ^6.0.0}
```

Rewrite two imports in the copied tests:

```bash
sed -i "s#package:beforeyougo_voice/voice/src/core/#package:corecheck/core/#g" test/*.dart
sed -i "s#package:flutter_test/flutter_test.dart#package:test/test.dart#g"    test/*.dart
```

Then `dart analyze && dart test`. The repo's tests import `flutter_test` so
teammates can run `flutter test` directly; `package:test` is API-compatible for
the pure-Dart assertions used here.

**This is only a shortcut for the core layer.** It cannot check anything in
`flutter/`, and `flutter analyze` catches things this misses — a missing
`dev_token_provider.dart` import got through the core check and was caught by
the real analyzer.

---

## What is not covered

Be honest about the gaps:

| Gap | Why |
|---|---|
| **The real API** | No key was used. See [`REALTIME_API.md §7`](REALTIME_API.md#7-confidence). |
| `WebRtcRealtimeTransport` | Needs a real peer connection. Verified by compiling and by a successful web build, not by execution. |
| `PlatformMicrophoneAccess` | Platform channels. Tests use `StubMicrophoneAccess`. |
| `VoiceAudioOutput` | `RTCVideoRenderer.initialize()` needs a platform channel. |
| `DebugEventLog` | Development-only widget. |

The pattern: **everything behind the transport interface is tested; the
transport implementation itself is not.** That is the trade the interface buys —
the logic most likely to be wrong is the logic most easily tested.

---

## Before you commit

```bash
flutter analyze    # must say "No issues found!"
flutter test       # must say "All tests passed!"
```

The suite is fast and timing-sensitive in places. If you touch the mock or
teardown, run it a few times:

```bash
for i in 1 2 3; do flutter test 2>&1 | tail -1; done
```
