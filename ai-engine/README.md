# BeforeYouGo — AI Engine

BeforeYouGo is a voice-based preparation assistant that helps users decide what to bring and what to do before a journey or activity. It collects relevant information, generates a personalized checklist, and updates preparation progress as users confirm items or change their plans.

This repository contains the standalone Node.js AI engine, not the complete mobile application or speech service.

## Features

- Context-aware conversation and follow-up questions.
- Personalized checklists for different journeys and activities.
- Structured JSON responses containing a spoken reply, journey details, checklist and progress.
- Essential and optional item priorities.
- Packing and unpacking confirmations, including selected local English commands.
- Local readiness checks that avoid unnecessary Gemini requests.
- Response validation, conservative duplicate prevention and limited duration correction.
- Primary and fallback Gemini models with per-attempt timeouts.
- Independent in-memory conversation objects.

## Requirements

- Node.js with native `--env-file` support (Node.js 26 was used during development).
- npm.
- A Gemini API key with access to the configured models.
- Internet access for AI-generated responses. Local operations can work without an AI request after a checklist has been generated.

## Installation

Open a terminal in the project directory. On Windows PowerShell, run:

```powershell
npm.cmd ci
Copy-Item .env.example .env
```

Only copy `.env.example` if `.env` does not already exist. Edit `.env` locally:

```dotenv
GEMINI_API_KEY=your_gemini_api_key_here
```

Replace the placeholder with your own key. Never commit the real `.env` file or embed the key in the mobile app. The backend must keep the key private. On other platforms, use `npm` instead of `npm.cmd` and the equivalent file-copy command.

## Run the terminal prototype

```powershell
npm.cmd start
```

Example conversation:

```text
You: I'm going to university for a three-hour final exam.
You: I need my student ID and an approved calculator.
You: I've packed my student ID.
You: Am I ready to leave?
You: exit
```

The terminal displays the AI reply, journey information, checklist and preparation progress. Actual AI recommendations vary.

## Run automated tests

```powershell
npm.cmd test
```

Individual suites:

```powershell
npm.cmd run test:validation
npm.cmd run test:duration
npm.cmd run test:edge
```

The edge-case suite loads `.env` when importing the engine. Its currently tested operations are local and do not require a live Gemini generation request.

Latest verified results: 4 validation tests, 4 duration tests and 9 edge-case tests passed (17 total). Package import and terminal startup also passed. These tests do not establish end-to-end mobile integration or successful live API availability.

## Project structure

```text
BeforeYouGo-AI/
├── conversation.js       # Public AI engine interface and model routing
├── systemPrompt.js       # AI behavior and recommendation instructions
├── responseSchema.js     # Gemini response schema
├── validation.js         # Response validation and progress calculation
├── localPacking.js       # Selected local packing/unpacking commands
├── duration.js           # Limited duration corrections
├── chat.js               # Terminal prototype
├── testValidation.js     # Validation tests
├── testDuration.js       # Duration tests
├── testEdgeCases.js      # Session and edge-case tests
├── test.js               # Development API test
├── listModels.js         # Development model listing utility
├── package.json
├── package-lock.json
├── .env.example
├── .gitignore
├── README.md
└── INTEGRATION.md
```

Local `.env`, `node_modules/` and backup files are intentionally excluded from version control.

## Configuration

The inspected engine configuration uses `gemini-3.5-flash-lite` as its primary model and `gemini-3.5-flash` as its fallback. Each generation attempt has a 30-second timeout, with a one-second delay before switching models on retryable failures. Model access, usage limits and availability depend on the API account and provider. The fallback does not guarantee a successful response.

## Known limitations

- AI checklists can omit important items, group independently packable items, or assign inaccurate priorities. Readiness describes the generated checklist, not a guarantee of safe or complete preparation.
- The duration correction covers selected English patterns only. Departure dates are not a separate structured field.
- Arabic AI responses worked in manual tests, but terminal rendering was imperfect. Local packing and readiness rules recognize selected English expressions; Arabic local processing and mobile RTL display still need work.
- External AI response times vary; temporary 503 errors have occurred. Local operations were measured at 0–1 ms in selected terminal tests, not including network or voice latency.
- Conversation state is in memory. Backend persistence, authenticated session ownership, same-session request serialization and end-to-end voice/mobile integration are not provided by the standalone engine.
- AI recommendations are not verified real-time medical, travel, regulatory or safety advice. Users must verify applicable requirements.

## Team integration

- Faisal: AI intelligence, recommendations, checklist processing and validation.
- Mubarak: Backend integration, session management and API delivery.
- Kassem: Speech recognition and text-to-speech integration.

See [INTEGRATION.md](INTEGRATION.md) for the engine contract and integration example.
