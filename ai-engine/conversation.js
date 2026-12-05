
const { GoogleGenAI } = require("@google/genai");

const SYSTEM_PROMPT = require("./systemPrompt");
const RESPONSE_SCHEMA = require("./responseSchema");
const { validateResponse } = require("./validation");

const ai = new GoogleGenAI({
    apiKey: process.env.GEMINI_API_KEY
});

const PRIMARY_MODEL = "gemini-3.5-flash-lite";
const FALLBACK_MODEL = "gemini-3.5-flash";

const TIMEOUT = 30000;
const {
    getLocalPackingResponse
} = require("./localPacking");
const { protectDuration } = require("./duration");
// Create a separate conversation session

function createConversation() {
    return {
        history: [],
        lastResponse: null
    };
}


// Delay before another attempt

function delay(ms) {
    return new Promise(resolve => setTimeout(resolve, ms));
}


// Identify temporary API errors

function isRetryable(error) {

    const message = String(error.message);
    const status = Number(error.status || error.code);

    return (
        [429, 500, 502, 503, 504].includes(status) ||
        /\b(429|500|502|503|504)\b/.test(message) ||
        message.includes("UNAVAILABLE") ||
        message.includes("RESOURCE_EXHAUSTED") ||
        message.includes("timed out")
    );
}


// Generate a structured AI response

async function generateResponse(contents, model) {

    const controller = new AbortController();

    let timer;

    try {

        const timeout = new Promise((resolve, reject) => {

            timer = setTimeout(() => {

                reject(new Error("AI request timed out"));

                controller.abort();

            }, TIMEOUT);

        });

        const request = ai.models.generateContent({

            model: model,

            contents: contents,

            config: {

                systemInstruction: SYSTEM_PROMPT,

                responseMimeType: "application/json",

                responseSchema: RESPONSE_SCHEMA,

                abortSignal: controller.signal

            }

        });

        return await Promise.race([
            request,
            timeout
        ]);

    } finally {

        clearTimeout(timer);

    }
}


// Process the user's message

function getLocalReadinessResponse(chat, userMessage) {

    if (!chat.lastResponse) {
        return null;
    }

    const message = userMessage
        .trim()
        .toLowerCase()
        .replace(/[?!.,]+$/g, "")
        .trim();

    const readinessQuestions = [
        "am i ready",
        "am i ready to leave",
        "am i ready to go",
        "am i fully prepared",
        "am i fully prepared for my interview",
        "what essential items are still missing",
        "what do i still need to pack",
        "what essential items are missing"
    ];

    if (!readinessQuestions.includes(message)) {
        return null;
    }

    const response = chat.lastResponse;
    const progress = response.progress;

    const remaining = progress.remainingEssentialItems;

    let replyText;

    if (!progress.checklistReady) {

        replyText =
            "Your checklist is still being prepared.";

    } else if (progress.userReady) {

        replyText =
            "All essential items on your current checklist " +
            "are completed.";

    } else if (remaining.length > 0) {

        const visibleItems = remaining.slice(0, 3);

        const additionalItems =
            remaining.length - visibleItems.length;

        replyText =
            "You still need to prepare: " +
            visibleItems.join(", ");

        if (additionalItems > 0) {
            replyText +=
                " and " + additionalItems + " more items";
        }

        replyText += ".";

    } else {

        replyText =
            "There is not enough checklist information " +
            "to confirm your readiness.";
    }

    return {
        ...response,
        replyText
    };
}

async function sendMessage(chat, userMessage) {

    if (
        typeof userMessage !== "string" ||
        !userMessage.trim()
    ) {
        throw new Error("Message cannot be empty.");
    }

    const startTime = Date.now();

const packingResponse = getLocalPackingResponse(
    chat,
    userMessage
);

if (packingResponse) {

    console.log("Processing packing update locally...");
    console.log("No Gemini API request required.");

    // Save the updated preparation state.

    chat.lastResponse = packingResponse;

    // Synchronize conversation history with the
    // updated checklist for future Gemini requests.

    const {
        progress,
        ...historyResponse
    } = packingResponse;

    chat.history.push({
        role: "user",
        parts: [
            { text: userMessage.trim() }
        ]
    });

    chat.history.push({
        role: "model",
        parts: [
            { text: JSON.stringify(historyResponse) }
        ]
    });

    const elapsed = Date.now() - startTime;

    console.log(
        "Response time: " + elapsed + " milliseconds"
    );

    return packingResponse;
}

const localResponse = getLocalReadinessResponse(
    chat,
    userMessage
);

if (localResponse) {

    console.log("Processing locally...");
    console.log("No Gemini API request required.");

    const elapsed = Date.now() - startTime;

    console.log(
        "Response time: " + elapsed + " milliseconds"
    );

    return localResponse;
}


    const userContent = {
        role: "user",
        parts: [
            { text: userMessage.trim() }
        ]
    };

    const contents = [
        ...chat.history,
        userContent
    ];

    const models = [
        PRIMARY_MODEL,
        FALLBACK_MODEL
    ];

    let lastError;

    for (let attempt = 0; attempt < models.length; attempt++) {

        const currentModel = models[attempt];

        try {

            console.log("AI is processing...");
            console.log("Model: " + currentModel);

            const response = await generateResponse(
                contents,
                currentModel
            );

            // Convert Gemini's JSON into a JavaScript object

            const parsedResponse = JSON.parse(response.text);


            // Validate the response and calculate progress

            const userMessages = contents
    .filter(content => content.role === "user")
    .flatMap(content =>
        content.parts
            .map(part => part.text)
            .filter(text => typeof text === "string")
    );

const correctedResponse = protectDuration(
    parsedResponse,
    userMessage,
    chat.lastResponse
);

const validatedResponse = validateResponse(
    correctedResponse,
    userMessages
);


            // Store only the original schema fields
            // in conversation history

            const {
                progress,
                ...historyResponse
            } = validatedResponse;


            // Update conversation history only
            // after successful validation

            chat.history.push(userContent);

            chat.history.push({
                role: "model",
                parts: [
                    {
                        text: JSON.stringify(historyResponse)
                    }
                ]
            });


            // Store the latest validated response

            chat.lastResponse = validatedResponse;


            // Calculate total response time

            const elapsed = (Date.now() - startTime) / 1000;

            console.log(
                "Response time: " +
                elapsed.toFixed(2) +
                " seconds"
            );

            return validatedResponse;

        } catch (error) {

            lastError = error;

            const hasFallback =
                attempt < models.length - 1;

            if (!isRetryable(error) || !hasFallback) {
                throw error;
            }

            console.log(
                "Primary model busy or slow."
            );

            console.log(
                "Switching to fallback model..."
            );

            await delay(1000);

        }
    }

    throw lastError;
}


module.exports = {
    createConversation,
    sendMessage
};
