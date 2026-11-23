# The OpenAI Realtime API, as this module uses it

What goes over the wire, which parts are confirmed, and which are not.

Everything here was read from the published documentation during development
and then exercised **only against the scripted mock**. Treat §7 as the
authority on confidence.

---

## 1. The thing most people get wrong

The Realtime API is **speech-to-speech**. There is no speech-to-text or
text-to-speech step, and this module performs neither.

A conventional voice assistant chains four services:

```
mic ─▶ [speech-to-text] ─▶ text ─▶ [LLM] ─▶ text ─▶ [text-to-speech] ─▶ speaker
```

This is not that. The model hears audio and speaks audio:

```
mic ─▶ [ audio ] ─▶ model ─▶ [ audio ] ─▶ speaker
                      │
                      └─▶ captions (text, alongside the audio)
```

**The module moves audio and collects captions.** It does not convert between
audio and text in either direction. That is also why it uses WebRTC rather than
plain HTTP: continuous audio in both directions at once is a phone call.

### Why there are two models

The two directions are not symmetrical:

| Direction | Where the text comes from |
|---|---|
| **Assistant → you** | Free. The model generated the speech, so it already knows the words. |
| **You → assistant** | Not free. Nothing transcribes you unless a transcription model is requested. |

| Role | Model | Set where |
|---|---|---|
| Hears, thinks, speaks | `gpt-realtime-2.1` | When the token is minted |
| Transcribes **your** speech | `gpt-live-transcribe` | `session.update` from the app |

> Omit the transcription model and the app works perfectly while the chat shows
> only the assistant's half. This is the single most likely way for the
> transcript to come out wrong.

### `gpt-live-1.1` is not a drop-in upgrade

There are now two distinct voice APIs. They are not interchangeable:

| API | Endpoint | Model |
|---|---|---|
| **Realtime** — what this module uses | `/v1/realtime` | `gpt-realtime-2.1` |
| **Live** — newer, different interface | `/v1/live/sessions` | `gpt-live-1.1` |

`gpt-live-1.1` is the newer flagship voice model but explicitly does **not**
support `/v1/realtime`. Changing the model string alone would break the
connection, not improve it. Moving to the Live API would mean a new
`RealtimeTransport` implementation.

---

## 2. Connecting

Three steps. Only the first belongs to the backend.

### Step 1 — mint an ephemeral token (backend)

```http
POST https://api.openai.com/v1/realtime/client_secrets
Authorization: Bearer <THE REAL API KEY>
Content-Type: application/json

{
  "session": {
    "type": "realtime",
    "model": "gpt-realtime-2.1",
    "audio": { "output": { "voice": "marin" } }
  }
}
```

Returns `{ "value": "ek_...", "expires_at": 1764000000 }`.

**The real key never leaves the server.** The app receives only the short-lived
secret. Implemented for local development in `dev_token_provider.dart`; in
production this is the backend's job.

### Step 2 — trade SDP for an answer (app)

```http
POST https://api.openai.com/v1/realtime/calls
Authorization: Bearer ek_...
Content-Type: application/sdp

v=0
o=- ... (the WebRTC offer)
```

The response body is the answer SDP, as plain text.

Two details that cost real time:

- **Post the body as bytes.** Passing a String makes Dart's `http` rewrite the
  header to `application/sdp; charset=utf-8`.
- **No `?model=` on this endpoint.** The model is fixed at mint time.
  `resolvedSdpUrl` only appends it when the endpoint was explicitly overridden.

### Step 3 — exchange events on a data channel

Label **`oai-events`**, fixed by the API. The app is the offering side, so the
app creates it — **before** `createOffer()`, or the offer won't describe it.

### Offer construction order

Order is not stylistic. Both of these must happen before `createOffer()`:

1. **Add the microphone track** — otherwise the offer carries no audio to send
   and the call is one-way.
2. **Create the data channel** — otherwise the offer doesn't describe it and no
   events arrive.

Then wait (briefly, capped) for ICE gathering: the answer comes back over plain
HTTP, so there is nowhere to trickle candidates to. The cap matters because an
unreachable STUN server would otherwise hold the call for the full timeout.

---

## 3. Client events — what the app sends

| Event | When | Where |
|---|---|---|
| `session.update` | Twice, right after the channel opens | `session_config.dart` |
| `input_audio_buffer.commit` | Push-to-talk release | `VoiceSession.commitTurn` |
| `response.create` | After a commit, or after typed text | `commitTurn` / `sendText` |
| `conversation.item.create` | Typed text | `VoiceSession.sendText` |

Audio itself is **not** a client event — it rides the WebRTC media track.

### `session.update`, sent as two events

```jsonc
// 1 — behaviour (the assistant's instructions and tools)
{ "type": "session.update",
  "session": { "type": "realtime",
               "instructions": "...",
               "tools": [ ... ] } }

// 2 — audio (transcription and turn detection)
{ "type": "session.update",
  "session": { "type": "realtime",
               "audio": {
                 "input": {
                   "transcription": { "model": "gpt-live-transcribe" },
                   "turn_detection": { "type": "semantic_vad" }
                 },
                 "output": { "voice": "marin" }
               } } }
```

**Why two.** A `session.update` is all-or-nothing: one field the server dislikes
rejects the whole event. Bundled, a wrong transcription model would silently
discard the instructions too — and the call would still work, just generic,
with nothing visibly broken. Split, they fail independently and the debug panel
shows which one was refused.

### Turn detection

| Mode | JSON |
|---|---|
| `semanticVad` | `{"type": "semantic_vad"}` |
| `serverVad` | `{"type": "server_vad", "threshold": …, "prefix_padding_ms": …, "silence_duration_ms": …}` |
| `disabled` | `null` — explicit null, which is why the key is always written when a mode is set |

With detection disabled the app must send `input_audio_buffer.commit` then
`response.create` itself. That is what push-to-talk does.

---

## 4. Server events — what arrives

Only these are acted on. Everything else becomes `UnhandledEvent` and is still
visible in the debug panel.

| Event | Meaning | Normalised to |
|---|---|---|
| `session.created` / `session.updated` | Session ready / configuration **accepted** | `SessionReady` |
| `conversation.item.input_audio_transcription.delta` | Fragment of **your** speech | `UserTranscriptDelta` |
| `conversation.item.input_audio_transcription.completed` | Your turn, final text | `UserTranscriptCompleted` |
| `conversation.item.input_audio_transcription.failed` | Couldn't transcribe you | `UserTranscriptFailed` |
| `response.output_audio_transcript.delta` | Fragment of the **assistant's** speech | `AssistantTranscriptDelta` |
| `response.output_audio_transcript.done` | Assistant's turn, final text | `AssistantTranscriptCompleted` |
| `input_audio_buffer.speech_started` | VAD heard you start | `SpeechStarted` |
| `input_audio_buffer.speech_stopped` / `.committed` | VAD heard you stop | `SpeechStopped` |
| `response.created` | Model began replying | `ResponseStarted` |
| `response.done` / `.completed` / `.cancelled` | Reply finished | `ResponseCompleted` |
| `error` / `response.failed` | Something was rejected | `RealtimeErrorEvent` |

Legacy names still accepted: `response.audio_transcript.delta` and
`.done` — the pre-rename spelling of the assistant transcript events.

### Fragments, not sentences

Transcript text arrives in pieces, each tagged with the `item_id` of the turn it
belongs to:

```jsonc
{"type": "...transcript.delta", "item_id": "item_7", "delta": "Pack "}
{"type": "...transcript.delta", "item_id": "item_7", "delta": "water"}
{"type": "...transcript.done",  "item_id": "item_7", "transcript": "Pack water."}
```

`TranscriptStore` accumulates by `item_id`, then **replaces** the accumulated
text with the authoritative `transcript` on completion — fragments can drop
under load, and a half-written packing list is worse than none.

### The substring trap

`input_audio_transcription` **contains** `audio_transcript` as a substring. In
`event_normalizer.dart` the user-transcription branch is therefore tested first.
Reverse the order and every user line is attributed to the assistant. Guarded
by the test `user transcription wins over the assistant branch`.

---

## 5. Field-name tolerance

The parsers accept several spellings on purpose, so a revision or a slightly
different backend doesn't break the app.

**Event payloads** — item id is read from `item_id`, then `item.id`, then
`response_id`; text from `delta`, `text`, then `transcript`.

**Backend token responses** — all of these work:

```jsonc
{ "value": "ek_..." }
{ "client_secret": { "value": "ek_...", "expires_at": 1764000000 } }
{ "token": "ek_..." }
```

Searched two levels deep through `client_secret`, `session`, `data`, `result`.
Secret keys: `value`, `client_secret`, `token`, `ephemeral_key`, `secret`.
Expiry accepts unix seconds or ISO-8601.

---

## 6. Rename resilience

Three layers, because transcript event names have already changed once:

1. **Exact match** on current and legacy names.
2. **Shape fallback** — anything mentioning `audio_transcript` and ending
   `.delta` is an assistant fragment, and so on. This absorbs most renames with
   no code change.
3. **`UnhandledEvent`** — unknown events are kept, so a rename shows up in the
   debug panel as a visible, fixable thing rather than a silent empty chat.

All of it lives in one function, so a genuine rename is a one-line fix.

---

## 7. Confidence

| Claim | Confidence | Basis |
|---|---|---|
| `/v1/realtime/calls` takes the offer as `application/sdp` | High | Docs, consistent |
| `/v1/realtime/client_secrets` mints ephemeral tokens | High | Docs, consistent |
| Data channel is `oai-events` | High | Docs |
| `gpt-realtime-2.1` is the Realtime model | High | Current guide example |
| `gpt-live-1.1` does **not** serve `/v1/realtime` | High | Model page states it |
| Assistant transcript event names | High | Docs + search agree |
| User transcription event names | High | Docs + search agree |
| **`gpt-live-transcribe` inside a speech-to-speech session** | **Medium** | Listed as a realtime transcription model, but the transcription guide describes it in a *transcription-session* context and says that session type rejects `semantic_vad`. Whether the same constraint applies to the nested `audio.input.transcription` of a realtime session is unconfirmed. |
| **`semantic_vad` + transcription together** | **Medium** | Same ambiguity |
| Exact `session.audio.input.*` nesting | Medium | One source page returned truncated |

### How to settle the medium rows in thirty seconds

Run against a real key, open the debug panel, and look at what arrives after
connecting:

- **`session.updated`** → accepted. Done.
- **`error`** → rejected. Read the message. If it names the transcription
  model, swap it:

```dart
VoiceSessionConfig.defaults().copyWith(
  transcriptionModel: VoiceSessionConfig.transcribeWhisper,  // or .transcribeAccurate
)
```

Because the updates are split, a rejection here costs only the transcript — the
assistant's instructions still applied.
