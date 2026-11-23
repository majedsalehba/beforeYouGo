# Troubleshooting

Ordered by how likely you are to hit it. Each row names the *symptom*, because
that is what you will actually have.

---

## Start with the debug panel

The harness has a bug icon in the app bar. It lists every raw event with how the
app classified it. Most problems below are diagnosed in about ten seconds by
looking at it.

What to look for:

| Seen | Means |
|---|---|
| `session.created` then `session.updated` | Connected and configured. Healthy. |
| `session.created` then `error` | Connected, but configuration was **rejected**. |
| `UnhandledEvent` where a transcript should be | An event was renamed. One-line fix. |
| Nothing at all | Never connected — the failure is before the channel opened. |

---

## No sound

| Symptom | Cause | Fix |
|---|---|---|
| Connected, chat fills in, **nothing audible — web** | `VoiceAudioOutput` not in the widget tree | Add it. A WebRTC audio track is silent until attached to an element. |
| Nothing audible, no browser error | Audio blocked pending a user gesture | The Start button is the gesture — make sure the call starts from a tap, not on page load. |
| Assistant interrupts itself mid-sentence | It is hearing itself through the speaker | Echo cancellation is requested but not honoured everywhere. Headphones confirm it in two seconds. |

## No transcript

| Symptom | Cause | Fix |
|---|---|---|
| **Only the assistant's lines appear** | Transcription not switched on | Set `transcriptionModel`. This is the most common transcript bug — see [`REALTIME_API.md §1`](REALTIME_API.md#1-the-thing-most-people-get-wrong). |
| Nothing appears at all, but audio works both ways | An event was renamed | Debug panel → look for `UnhandledEvent`. Fix in `event_normalizer.dart`. |
| User lines attributed to the assistant | Fallback ordering in the normalizer | `input_audio_transcription` contains `audio_transcript` as a substring; the user branch must be tested first. There is a test for this. |
| Lines appear then vanish | A turn transcribed to nothing | Intentional — silent turns are removed rather than leaving an empty bubble. |

## No microphone

| Symptom | Cause | Fix |
|---|---|---|
| **Permission dialog never appears — Android** | `RECORD_AUDIO` missing from the manifest | [`PLATFORM_SETUP.md`](PLATFORM_SETUP.md). The APK installs and launches fine, then fails on Start. |
| **App dies instantly on Start — iOS** | `NSMicrophoneUsageDescription` missing | iOS kills the app outright. Add it to `Info.plist`. |
| No microphone on `http://192.168.x.x` | `getUserMedia` needs a secure context | Use `localhost` or real HTTPS. `flutter run -d chrome` is fine. |
| "Couldn't open the microphone" | Another app holds it | Close it. Common with video-call apps. |
| Denied once and never asked again | Permanently denied | `MicrophoneAccess.isPermanentlyDenied()` then `openSettings()`. |

## Connection failures

| Symptom | Cause | Fix |
|---|---|---|
| "The server refused to start a voice session (401)" | The **backend's** key is wrong | The app never holds a key. This is Mubarak's side. |
| "(429)" | Rate limited or out of credit | Check the OpenAI account. Realtime audio is billed per minute. |
| **SDP exchange returns 400, no clear reason** | Content type rewritten to `application/sdp; charset=utf-8` | Already handled by posting bytes. If it recurs, check the exact header. The server's explanation is in the exception's `cause`. |
| "Connecting to the voice service timed out" | Data channel never opened | Usually a network blocking UDP. Try another network; corporate wifi often breaks WebRTC. |
| "The voice service sent an answer the app could not read" | Response wasn't SDP | Almost always an error body. Check `cause`. |
| Connects, then drops after ~60s | Ephemeral token expired mid-call | Tokens are short-lived; check `expires_at`. A long gap between minting and connecting burns the window. |

## Replies are wrong

| Symptom | Cause | Fix |
|---|---|---|
| **Generic replies that ignore the instructions** | A `session.update` was rejected | Debug panel → `error` instead of `session.updated`. Because the updates are split, this costs only the half that failed. |
| Cuts you off mid-sentence | Voice-activity detection too eager | `TurnDetectionMode.serverVad` with a longer `vadSilenceDurationMs`, or `disabled` for push-to-talk. |
| Doesn't realise you finished | Detection too conservative | Lower `vadSilenceDurationMs`, or use push-to-talk. |
| Wrong language | No language hint | `transcriptionLanguages: ['en', 'ar']`. |

## Development

| Symptom | Cause | Fix |
|---|---|---|
| **Replies are scripted when you expected real ones** | No backend URL and no key → mock fallback | Check for the banner. See [Architecture §7](ARCHITECTURE.md#7-which-backend-gets-used). |
| Key passed but still scripted | Key not reaching the build | `DevApiKeyTokenProvider.isConfigured` is compile-time — a hot reload won't pick up a new `--dart-define`. Full restart. |
| Chat cleared on restarting a call | `transcript.clear()` in `start()` | Intentional. Finished lines already reached `finalizedTurns`. One line to change if the team prefers otherwise. |
| A widget test hangs | `await controller.start()` on a fake clock | See [`TESTING.md`](TESTING.md#the-fake-clock--read-this-before-writing-a-widget-test). |
| `pumpAndSettle` times out | The button pulses while live, so the tree never settles | Use explicit `pump(Duration)`. |
| Deprecation warnings about `package:flutter/material.dart` | Flutter ≥ 3.47 prefers `material_ui` | Silenced deliberately in `analysis_options.yaml`; adopting it would force everyone onto a very recent SDK. |

---

## Getting more detail out of an error

Every `VoiceException` carries a user-safe `message` and a developer-facing
`cause` — the server's actual explanation. `toString()` includes both:

```dart
try {
  await controller.start();
} on VoiceException catch (e) {
  debugPrint('$e');          // message + cause
  debugPrint('${e.cause}');  // the raw server response
}
```

`controller.lastError` holds only the user-facing half, by design — it goes
straight on screen.

---

## Still stuck

1. Does it work in mock mode? → If yes, the module is fine; the problem is the
   token, the network, or the configuration.
2. Does `flutter test` pass? → If no, the logic broke; read the failure.
3. What does the debug panel show after connecting? → That answers most of the
   rest.
