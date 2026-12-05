# BeforeYouGo — AI Integration Guide

This guide describes the existing CommonJS AI module and a proposed integration contract. It is not a separate backend implementation.

## 1. Architecture

```text
Mobile microphone
    ↓
Speech recognition (Kassem)
    ↓ text
Backend / session management (Mubarak)
    ↓
AI engine (Faisal)
    ├── Local packing / readiness processing
    └── Gemini reasoning → duration protection → validation
    ↓ structured response
Backend → Mobile checklist and progress
        → Text-to-speech using replyText (Kassem)
```

## 2. Install and configure

Install dependencies using `npm ci` in the AI project directory. Set `GEMINI_API_KEY` in the backend environment before importing the AI engine. For local development, Node's `--env-file=.env` can load the key at startup. The key must never be sent to the mobile client.

Copy the AI project into an agreed backend location, or import it as a local package. The example below assumes it is a subdirectory named `BeforeYouGo-AI` next to the backend source file. Adjust the path to the team's repository layout.

```javascript
const {
    createConversation,
    sendMessage
} = require("./BeforeYouGo-AI");
```

The package entry point is `conversation.js`. The module exports these two functions.

## 3. Public interface

### createConversation()

Returns a fresh conversation object:

```javascript
{
    history: [],
    lastResponse: null
}
```

Create one instance per independent preparation session. Keep the same instance for subsequent messages. The object is mutable; the backend should treat its internals as private to the AI engine.

### sendMessage(chat, userMessage)

An asynchronous function that accepts the conversation object and a non-empty string. It returns a validated response object or rejects with an error.

```javascript
async function example() {
    const chat = createConversation();

    const first = await sendMessage(
        chat,
        "I'm going to university for a three-hour final exam."
    );
    console.log(first.replyText);

    const second = await sendMessage(
        chat,
        "I've packed my student ID."
    );
    console.log(second.checklist);
    console.log(second.progress);
}

example().catch(() => {
    console.error("Unable to complete the AI request.");
});
```

This is a live example: it requires model access for generation. The second message may be processed locally if the item exists and matches the supported rules.

## 4. Suggested backend API contract

These routes are proposals for Mubarak to adapt to the existing backend; they are not currently implemented by the AI package.

| Method | Route | Purpose |
|---|---|---|
| POST | `/api/sessions` | Create a new preparation session |
| POST | `/api/sessions/:sessionId/messages` | Send a text message to that session |
| DELETE | `/api/sessions/:sessionId` | End and remove that session |

The server must generate session identifiers and associate them with an authenticated user (or an appropriately secured anonymous session). Never authorize access solely on the basis of a supplied session ID.

Example message request body:

```json
{
  "message": "I've packed my student ID."
}
```

Example successful message response (illustrative, not a recorded API response):

```json
{
  "replyText": "Student ID is now marked as packed.",
  "status": "ready",
  "journey": {
    "destination": "university",
    "purpose": "final exam",
    "duration": "three hours"
  },
  "checklist": [
    {
      "item": "Student ID",
      "category": "Documents and identification",
      "priority": "essential",
      "reason": "Required for exam entry",
      "packed": true
    },
    {
      "item": "Pen",
      "category": "Activity-specific equipment",
      "priority": "essential",
      "reason": "Needed to write the exam",
      "packed": false
    },
    {
      "item": "Water bottle",
      "category": "Food and hydration",
      "priority": "optional",
      "reason": "Useful for hydration, if permitted",
      "packed": false
    }
  ],
  "progress": {
    "totalItems": 3,
    "completedItems": 1,
    "totalEssentialItems": 2,
    "completedEssentialItems": 1,
    "completionPercentage": 33,
    "checklistReady": true,
    "userReady": false,
    "remainingEssentialItems": ["Pen"],
    "remainingOptionalItems": ["Water bottle"]
  }
}
```

## 5. Response fields

| Field | Meaning |
|---|---|
| `replyText` | Natural-language response to display and speak |
| `status` | `collecting_information` or `ready`; checklist generation state |
| `journey.destination` | Destination or activity location |
| `journey.purpose` | User's purpose |
| `journey.duration` | Duration as text; an empty string means unknown |
| `checklist` | Current checklist snapshot, not a list of changes |
| `checklist[].item` | Item or preparation task name |
| `checklist[].category` | Category label |
| `checklist[].priority` | `essential` or `optional` |
| `checklist[].reason` | Explanation for the recommendation |
| `checklist[].packed` | Whether the item/task is confirmed complete |
| `progress` | JavaScript-derived preparation statistics |

`status: "ready"` means the checklist is considered ready, not that the user has finished packing. `progress.userReady` is true when the checklist is ready, non-empty and no listed essential items remain unpacked. Optional items can remain incomplete. `completionPercentage` counts all checklist entries and is rounded to the nearest integer; an empty checklist reports 0%.

Treat this as readiness against the current AI-generated list, not a guarantee of safety or completeness.

## 6. Backend session management (Mubarak)

The engine does not manage user accounts, HTTP routes, authorization or database storage. The backend should:

- Create and retain an independent conversation object for each session.
- Verify session ownership on every operation.
- Serialize messages for the same session because simultaneous calls may overwrite state or reorder history.
- Expire idle sessions and limit session count, message length and request rates.
- Return only the validated response, not internal history or credentials.
- Preserve the last successful checklist on errors and avoid blindly resending a request that might already have completed.
- Avoid logging sensitive conversation text. Apply appropriate consent, retention and privacy controls before handling real personal information, including information sent to the external AI provider.

A minimal per-session queue helper is shown below. It is an illustrative backend utility, not an authenticated HTTP service.

```javascript
function newSession() {
    return {
        chat: createConversation(),
        pending: Promise.resolve()
    };
}

function processMessage(session, message) {
    const job = session.pending.then(() =>
        sendMessage(session.chat, message)
    );

    // A failed request must not block later requests.
    session.pending = job.catch(() => {});
    return job;
}
```

Call `processMessage` only after authenticating the requester, checking ownership and validating the message. Add request limits and lifecycle management outside this helper. The client should also prevent accidental duplicate submissions while processing.

The current module keeps history and the latest response in memory. A server restart loses that state unless persistence is separately implemented. Multiple backend instances require a coordinated storage and concurrency design.

## 7. Speech integration (Kassem)

1. Convert the user's speech to text.
2. Send the recognized text through the backend to the active session.
3. Wait for the validated response.
4. Speak `response.replyText` only, not the entire JSON object.
5. Display the same reply as a chat message.
6. Render the checklist and progress separately in the mobile interface.

Use speech and TTS language settings appropriate to the user's language. Arabic right-to-left rendering must be verified on the actual app. Avoid overlapping speech playback and microphone capture if they interfere with recognition.

## 8. Mobile UI behavior

- Replace the displayed checklist with each successful response snapshot instead of appending it.
- Use `packed` for each checkbox, `priority` to distinguish essential and optional entries, and `progress.completionPercentage` for progress.
- Use `progress.userReady` rather than interpreting a natural-language readiness claim.
- Show a collecting-information state when `status` is `collecting_information`.
- Keep the last valid checklist visible while processing or if a request fails.
- The module currently has no stable checklist item IDs or separate checkbox-update API. A supported text confirmation can update an item, but a production checkbox endpoint and stable IDs require further design. Do not silently modify only the mobile copy while leaving the AI session unchanged.

## 9. Errors and latency

The primary model is `gemini-3.5-flash-lite`; the fallback is `gemini-3.5-flash`. The current module attempts fallback for selected temporary errors, including 429 and 503, and timeouts. Each attempt has a 30-second timeout with a one-second delay before fallback. The two attempts can therefore take approximately 61 seconds plus overhead. Local processing is much faster but only covers supported operations.

Suggested backend error mapping (to implement in the backend):

| Condition | Suggested HTTP status |
|---|---|
| Empty or invalid message | 400 |
| Unauthenticated request | 401 |
| Missing or inaccessible session | 404 |
| Rate limit | 429 |
| Temporary upstream unavailability | 503 |
| Upstream timeout | 504 |
| Invalid upstream response or unexpected server failure | 502 or 500, as appropriate |

Return safe error messages to the app; do not expose raw API errors or credentials. Coordinate backend, proxy and mobile timeout settings with the engine's retry budget. Do not assume aborting the client request cancels all upstream processing. Provide a visible processing state and a retry option if the operation fails.

## 10. Integration acceptance tests

The following are proposed end-to-end tests; they have not yet been completed:

- Voice input creates a valid checklist and the spoken reply matches `replyText`.
- Follow-up speech uses the same session and preserves context.
- Two users cannot access or modify each other's preparation sessions.
- Concurrent messages in one session are processed in order.
- A local packing or readiness operation updates the mobile checklist correctly.
- An AI error leaves the previous checklist intact and displays a safe error.
- Arabic input, Arabic TTS and right-to-left rendering work correctly.
- Ending a session releases its state and starting a new one does not reuse the old checklist.
- The API key is never included in the mobile application, API response or version control.

## 11. Prototype limitations

Checklist completeness, correct essential/optional classification, independent item naming, multilingual local processing and duration inference remain imperfect. Date and transport mode are not separate structured journey fields. Semantic duplicate detection handles selected cases, not every synonym. Live API reliability, concurrent backend behavior, secure session management and the integrated mobile experience still need testing.

This module is suitable for prototype integration, subject to those limitations. It is not a production safety or medical decision system.
