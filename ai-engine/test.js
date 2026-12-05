

const { GoogleGenAI } = require("@google/genai");
const SYSTEM_PROMPT = require("./systemPrompt");

const ai = new GoogleGenAI({
    apiKey: process.env.GEMINI_API_KEY
});

async function testAI() {
    try {
        const response = await ai.models.generateContent({
            model: "gemini-3.1-flash-lite",

            contents: "I am going to university tomorrow for a final exam.",

            config: {
                systemInstruction: SYSTEM_PROMPT
            }
        });

        console.log("BeforeYouGo AI:");
        console.log(response.text);

    } catch (error) {
        console.error("AI Error:", error.message);
    }
}

testAI();
