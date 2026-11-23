# CLAUDE.md

Guidance for AI agents working in this repository. Humans: start with
[`README.md`](README.md).

---

## What this repo is

Kassem's slice of **BeforeYouGo**, a six-person hackathon project: voice chat,
microphone controls, and the live transcript. A Flutter module that connects to
the OpenAI Realtime API over WebRTC.

**It is built to be merged into a team repo that does not exist yet.** That
single fact explains most of the structure, and several "obvious improvements"
would break it. Read §3 before changing layout.

Owner: Mohammed Kassem `<msamikassem@gmail.com>`. All commits are in his name —
keep it that way; the attribution is the record of who built what.

---

## Read these first

| Doc | For |
|---|---|
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | **Start here.** How it fits together and why. |
| [`docs/API_REFERENCE.md`](docs/API_REFERENCE.md) | Every public symbol. |
| [`docs/REALTIME_API.md`](docs/REALTIME_API.md) | The wire protocol, and what is unverified. |
| [`docs/INTEGRATION.md`](docs/INTEGRATION.md) | How callers use it; the seam with each teammate. |
| [`docs/TESTING.md`](docs/TESTING.md) | Test layout and the fake-clock trap. |
| [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) | Symptom → cause. |
| [`docs/GLOSSARY.md`](docs/GLOSSARY.md) | WebRTC and realtime vocabulary. |
| [`docs/PLATFORM_SETUP.md`](docs/PLATFORM_SETUP.md) | Per-platform edits. |

---

## 1. Verifying your work

```bash
flutter analyze    # must print "No issues found!"
flutter test       # must print "All tests passed!"  (57 tests)
```

Both must pass before you commit. The suite is fast (~1s) and timing-sensitive
in places; if you touch `mock_transport.dart` or teardown logic, run it three
times.

**Flutter may not be installed.** This repo was developed with the SDK in a
scratch directory. If `flutter` is missing, either install it or use the
Dart-only path for the `core/` layer described in
[`TESTING.md`](docs/TESTING.md#verifying-without-flutter) — but note that the
Dart-only path **cannot** catch everything. A missing import in
`voice_session_controller.dart` passed the core check and was caught only by
`flutter analyze`.

Do not add platform folders to run a build. To verify a build, copy `lib/`,
`pubspec.yaml` and `analysis_options.yaml` to a scratch directory, run
`flutter create . --platforms web` **there**, and build in the copy.

---

## 2. Hard invariants

Breaking any of these is a regression, not a style choice.

1. **`lib/voice/src/core/` must not import `package:flutter`.** Pure Dart only
   (`package:http` is fine). It is what makes the logic testable without a
   device. If your code needs Flutter, it belongs in `src/flutter/`.
2. **Event `type` strings are compared only in
   `RealtimeEventNormalizer.normalize()`.** Everything downstream switches on
   sealed `RealtimeEvent` types. Do not add a string comparison elsewhere.
3. **`RealtimeTransport.connect()` must not resolve until events can flow.**
   `VoiceSession` sends configuration immediately after. Resolve early and the
   configuration vanishes silently.
4. **`VoiceSession` takes a transport *factory*, never an instance.** A closed
   peer connection cannot be reopened.
5. **No API key may reach the repo.** Keys come from `--dart-define` with no
   default and no file. Never add a fallback.
6. **Mock mode stays the zero-configuration default.** A fresh clone must run
   with no key, no backend, no setup — and must say so via `isUsingMock`.
7. **`lib/voice/` imports nothing outside itself** except `flutter`,
   `flutter_webrtc`, `permission_handler`, and `http`.

---

## 3. Do not "fix" these

Each looks like an oversight. Each is deliberate. Full reasoning in
[Architecture §11](docs/ARCHITECTURE.md#11-decisions-you-might-otherwise-undo).

| Tempting change | Why not |
|---|---|
| Run `flutter create` to add `android/`, `ios/`, `web/` | They belong to the app-shell repo. Duplicates cause merge conflicts. |
| Promote `lib/demo/` to the real Start screen | It is a harness. Muath owns the Start screen; this gets deleted on merge. |
| Delete the 1×1 `SizedBox` in `VoiceAudioOutput` | A WebRTC audio track is silent on the web until attached to an element. |
| Merge the two `session.update` events into one | It is all-or-nothing; bundling means a bad audio field silently discards the instructions. |
| `await` the subscription cancels in `_teardown()` | Wedged Stop forever under the fake clock. Cancel takes effect immediately anyway. |
| Post the SDP offer as a String | `http` rewrites the header to `application/sdp; charset=utf-8`. |
| Append `?model=` to the default SDP endpoint | The model is fixed at mint time. |
| Migrate to `package:material_ui` | Needs Flutter ≥ 3.47; would force the whole team onto a very recent SDK. Reasoning is in `analysis_options.yaml`. |
| Merge `VoiceConnectionState` and `ConversationActivity` | They change independently; merging is combinatorial. |
| Swap `gpt-realtime-2.1` for `gpt-live-1.1` | Different API (`/v1/live/sessions`). It would break the connection. |
| Remove `transcript.clear()` from `start()` | Possibly correct, but it is a **product** decision. Ask; don't assume. |

---

## 4. Code conventions

- **Dart 3 features are used freely** — sealed classes, exhaustive `switch`
  expressions, pattern matching. Match the surrounding style.
- **Document *why*, not *what*.** The codebase explains reasoning and trade-offs;
  it does not narrate syntax. A comment saying what a line does is noise; one
  saying why it is ordered that way is the point.
- **Comments earn their place.** If a decision has a non-obvious reason, write
  it down — especially if a future reader might "simplify" it away.
- **Public members carry doc comments.** `///`, written for a teammate who has
  not read the rest of the file.
- **Error messages are user-facing.** `VoiceException.message` goes straight on
  screen — write it for a traveller, not a developer. Put the technical detail
  in `cause`.
- 80-column lines. `flutter_lints` plus the extra rules in
  `analysis_options.yaml`.

---

## 5. Traps that have already bitten

Real bugs that shipped here. Each has a test now.

| Trap | What happened |
|---|---|
| **Substring ordering** | `input_audio_transcription` *contains* `audio_transcript`. Testing the assistant branch first attributes every user line to the assistant. |
| **Dead branch in `forApp`** | `--dart-define=OPENAI_API_KEY` silently fell through to the mock while three documents said it worked. It compiled and returned a working controller. |
| **Awaiting `cancel()`** | Its future is not guaranteed to complete; under the fake clock it never did, wedging the session in `closing`. |
| **Unhandled completer error** | On connect timeout, the data-channel completer was completed with an error nobody was listening for — an unhandled async exception. |
| **`cause` invisible** | `toString()` omitted it, so the server's actual explanation went nowhere. |
| **Racy mute test** | Used the auto-playing mock; the turn streamed before mute landed. Use `autoPlay: false` when the assertion races the script. |

---

## 6. Writing tests

`testWidgets` runs on a **fake clock**:

```dart
await controller.start();        // ✗ hangs — waits on a timer nothing advances
unawaited(controller.start());   // ✓ then drive the clock
await _advance(tester, steps: 6);
```

Never `pumpAndSettle` — the Start button pulses while live, so the tree never
settles. Full guidance in [`TESTING.md`](docs/TESTING.md).

If you add a branch to `VoiceSessionController.forApp`, add a case to
`test/widgets/controller_routing_test.dart`. A mis-wired branch there is
invisible: it compiles and quietly runs on scripted replies.

---

## 7. What is not verified

**This has never run against a real API key.** Compiles clean, 57 tests pass,
web build succeeds — all against the scripted mock.

The session-configuration field names (`gpt-live-transcribe`, `semantic_vad`,
the nesting under `session.audio.input`) come from published docs that were
internally inconsistent on this point. Confidence table:
[`REALTIME_API.md §7`](docs/REALTIME_API.md#7-confidence).

**Do not describe this module as verified against the live API.** If you are
asked whether it works, the honest answer is: the logic is tested, the protocol
is not.

---

## 8. Commits

Conventional-commit prefixes (`feat(scope):`, `fix(scope):`, `docs:`,
`test:`, `chore:`). The body explains **why**, and names the failure mode if the
change prevents one — several commits here record the bug that motivated them.

```bash
git config user.name   # must be "Mohammed Kassem"
git config user.email  # must be "msamikassem@gmail.com"
```

Work happens on `feature/voice-kassem`. Do not commit secrets, platform
folders, or build output.
