# Glossary

Vocabulary used across this module and in the OpenAI docs. If a term in the
code or a commit message is unfamiliar, it is probably here.

---

## Audio and the model

**Speech-to-speech** — A model that takes audio in and emits audio out, with no
text step between. The Realtime API works this way, which is why this module
performs no speech recognition or synthesis. Contrast with the conventional
chain of speech-to-text → LLM → text-to-speech.

**Transcript / caption** — Text of what was said, sent *alongside* the audio.
The module collects and assembles these; it does not produce them from the
audio.

**STT (speech-to-text) / TTS (text-to-speech)** — The conversion steps a
conventional voice app performs. **Neither happens in this module.** The only
place transcription appears is the separate model that captions *your* speech,
which the server runs, not the app.

**Turn** — One person's contribution to the conversation. Each turn is one
`TranscriptEntry` and has an `item_id`.

**Barge-in** — Talking over the assistant while it is still speaking. The server
handles the interruption; the module just reflects it in `activity`.

**VAD (voice activity detection)** — Deciding when someone has finished
speaking. Done by the *server*, not the app.

| Mode | How it decides |
|---|---|
| `semantic_vad` | Meaning as well as silence. Most natural. |
| `server_vad` | Silence thresholds. Steadier in a noisy place. |
| disabled | The app decides — push-to-talk. |

**Push-to-talk** — Hold a button to talk, release to send. What you use when
automatic detection keeps cutting you off. Requires the app to send
`input_audio_buffer.commit` and `response.create` itself.

---

## WebRTC

**WebRTC** — The protocol browsers use for live audio and video calls. Used here
because it handles echo cancellation, jitter buffering and packet-loss recovery
— the things that make a conversation feel like a phone call rather than a
walkie-talkie.

**Peer connection** — The live link itself. `RTCPeerConnection` in code.
**Single-use**: once closed it cannot be reopened, which is why `VoiceSession`
takes a transport *factory*.

**SDP (Session Description Protocol)** — A block of text describing what audio a
side can send and receive. Looks like `v=0\no=- ...`.

**Offer / answer** — The handshake. The app creates an **offer** describing what
it wants, POSTs it, and the service returns an **answer**. Here this happens
over plain HTTP rather than a signalling server.

**ICE / ICE candidate** — Working out a network path between two machines. Each
**candidate** is one possible route. "Gathering" is collecting them.

Because the answer arrives over plain HTTP, there is nowhere to send candidates
discovered later — so the module waits (briefly, capped) for gathering to finish
and sends one complete offer. The cap exists because an unreachable STUN server
would otherwise hold the call for the full timeout.

**STUN / TURN** — Servers that help with that. STUN tells a machine how it looks
from outside a home router; TURN relays traffic when a direct path is
impossible. Only STUN is configured here.

**Media track** — One stream of audio. The microphone is an outgoing track; the
assistant's voice is an incoming one.

**Muting vs stopping a track** — `track.enabled = false` keeps the call up and
unmutes instantly. `track.stop()` ends it. The module mutes; it stops only on
teardown, where it matters because the OS keeps showing the in-use indicator
until every track is stopped.

**Data channel** — A side channel on the same connection for arbitrary data.
Carries the text events while audio rides the media tracks. Labelled
`oai-events`, fixed by the API.

**Trickle ICE** — Sending candidates as they are discovered rather than waiting.
**Not used here** — there is no channel to trickle on.

---

## Auth

**Ephemeral token / client secret** — A short-lived credential (`ek_...`) that
authorises one call. Minted by the backend using the real API key; the app only
ever sees the ephemeral one. A captured one is worth almost nothing.

**Why it matters:** an APK is a zip file. Anything compiled into the app is
public.

**`--dart-define`** — Passes a value into a Flutter build at compile time, read
with `String.fromEnvironment`. Used for `BEFOREYOUGO_API_BASE` and the
development-only `OPENAI_API_KEY`. Compile-time, so **a hot reload will not pick
up a change** — restart.

---

## Events

**Event** — One JSON message on the data channel, identified by `type`.

**Client event / server event** — Sent by the app / sent by the service.

**Delta** — A fragment. Transcript text arrives word by word, each tagged with
the `item_id` of its turn, and must be accumulated.

**`item_id`** — The server's identifier for a turn. Stable for its lifetime,
which is what lets fragments find the line they belong to. Becomes
`TranscriptEntry.id`.

**Normalisation** — Mapping the service's event names onto the module's own
types, in exactly one function, so a rename is a one-line fix. See
[Architecture §5](ARCHITECTURE.md#5-event-names-are-compared-in-exactly-one-function).

**Finalisation** — The point at which a line is complete and safe to save. The
server's completed text replaces whatever the fragments accumulated.

---

## Flutter

**`ChangeNotifier`** — Flutter's basic "something changed, rebuild" mechanism.
`VoiceSessionController` is one, so it works with `ListenableBuilder`,
`provider`, or a bare `addListener`.

**Broadcast stream** — A stream that allows many listeners. All the module's
event streams are broadcast, so the UI, the history layer and the debug panel
can each listen independently.

**`unawaited`** — Marks a future as deliberately not awaited. Used where
awaiting would be wrong, not merely unnecessary — see
[Architecture §11](ARCHITECTURE.md#11-decisions-you-might-otherwise-undo).

**Fake clock** — In `testWidgets`, timers fire only when the test pumps. The
single biggest gotcha when testing this module. See
[`TESTING.md`](TESTING.md#the-fake-clock--read-this-before-writing-a-widget-test).

**Platform channel** — How Dart calls native code. Why `flutter_webrtc` and
`permission_handler` cannot run in a plain unit test.

---

## This project

**BeforeYouGo** — The app. You say where you are going and why; it tells you what
to take.

**The harness** — `lib/demo/`. A standalone app for developing and demoing the
voice module. **Not** the real Start screen, and deleted on merge.

**Mock mode** — Running against `MockRealtimeTransport`, which replays a scripted
conversation using the same event names as the real service. The
zero-configuration default.

**The module** — `lib/voice/`. The actual deliverable, self-contained.
