
const { validateResponse } = require("./validation");


function normalizeName(name) {

    return name
        .toLowerCase()
        .trim()
        .replace(/\s+/g, " ");
}


// Recognize selected alternative item names

function canonicalName(name) {

    const normalized = normalizeName(name);

    const aliases = new Map([
        ["student id card", "student id"],
        ["approved calculator", "calculator"],
        ["gym shoes", "sneakers"],
        ["water bottle", "water bottle"]
    ]);

    return aliases.get(normalized) || normalized;
}


// Process straightforward packing confirmations

function getLocalPackingResponse(chat, userMessage) {

    if (!chat.lastResponse) {
        return null;
    }

    const message = userMessage
        .toLowerCase()
        .replace(/’/g, "'")
        .trim()
        .replace(/[.!]+$/, "");

    // Only accept explicit packing or unpacking
    // statements involving a single existing item.

    const match = message.match(
        /^i(?:'ve| have)? (?:already )?(packed|unpacked) (?:my |the )?(.+)$/
    );

    if (!match) {
        return null;
    }

    const packed = match[1] === "packed";
    const itemName = match[2].trim();

    // Send complex or ambiguous instructions to Gemini.

    if (/\b(and|but|except|not|or)\b|[,;/]/.test(itemName)) {
        return null;
    }

    const previousResponse = chat.lastResponse;

    const targetName = canonicalName(itemName);

    const matches = previousResponse.checklist.filter(
        item => canonicalName(item.item) === targetName
    );

    // Only proceed when exactly one item matches.

    if (matches.length !== 1) {
        return null;
    }

    const matchedItem = matches[0];

    // Do not accidentally complete grouped items
    // or non-physical preparation tasks.

    if (
        /\b(and|or)\b|[,;/]/i.test(matchedItem.item) ||
        normalizeName(matchedItem.category) === "preparation tasks"
    ) {
        return null;
    }

    const checklist = previousResponse.checklist.map(
        item => {

            if (item === matchedItem) {

                return {
                    ...item,
                    packed: packed
                };
            }

            return { ...item };
        }
    );

    const replyText =
        matchedItem.item +
        (packed
            ? " is now marked as packed."
            : " is now marked as unpacked.");

    return validateResponse({
        ...previousResponse,
        replyText,
        checklist
    });
}


module.exports = {
    getLocalPackingResponse
};
