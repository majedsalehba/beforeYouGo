
function validateStructure(response) {

    if (!response || typeof response !== "object") {
        throw new Error("Invalid AI response.");
    }

    if (
        typeof response.replyText !== "string" ||
        !response.replyText.trim()
    ) {
        throw new Error("Invalid replyText.");
    }

    if (!["collecting_information", "ready"].includes(response.status)) {
        throw new Error("Invalid checklist status.");
    }

    if (!response.journey || typeof response.journey !== "object") {
        throw new Error("Invalid journey information.");
    }

    const journeyFields = [
        "destination",
        "purpose",
        "duration"
    ];

    for (const field of journeyFields) {
        if (typeof response.journey[field] !== "string") {
            throw new Error("Invalid journey field: " + field);
        }
    }

    if (!Array.isArray(response.checklist)) {
        throw new Error("Invalid checklist.");
    }

    for (const item of response.checklist) {

        if (
            !item ||
            typeof item.item !== "string" ||
            !item.item.trim() ||
            typeof item.category !== "string" ||
            typeof item.reason !== "string" ||
            typeof item.packed !== "boolean" ||
            !["essential", "optional"].includes(item.priority)
        ) {
            throw new Error("Invalid checklist item.");
        }
    }
}



function removeDuplicates(
    checklist,
    journey = {},
    userMessages = []
) {

    const uniqueItems = new Map();

    const userText = userMessages
        .join(" ")
        .toLowerCase()
        .replace(/é/g, "e");

    const mentionsCV = /\bcv\b/.test(userText);
    const mentionsResume = /\bresume\b/.test(userText);

    const isInterview = /interview/i.test(
        journey.purpose || ""
    );

    // Merge CV and resume only in a relevant
    // interview context where the user mentioned
    // one term, not both.

    const mergeCVResume =
        isInterview && (mentionsCV !== mentionsResume);

    function getKey(name) {

        const normalized = name
            .trim()
            .toLowerCase()
            .replace(/\s+/g, " ")
            .replace(/é/g, "e");

        const aliases = new Map([
            ["student id card", "student id"],
            ["student identification card", "student id"]
        ]);

        if (
            mergeCVResume &&
            ["cv", "resume"].includes(normalized)
        ) {
            return "cv-resume";
        }

        return aliases.get(normalized) || normalized;
    }

    for (const item of checklist) {

        const key = getKey(item.item);

        if (!uniqueItems.has(key)) {

            uniqueItems.set(key, { ...item });

        } else {

            const existing = uniqueItems.get(key);

            const packed =
                existing.packed && item.packed;

            const priority =
                existing.priority === "essential" ||
                item.priority === "essential"
                    ? "essential"
                    : "optional";

            // Prefer the document name explicitly
            // mentioned by the user.

            if (key === "cv-resume") {

                const preferredName =
                    mentionsCV ? "cv" : "resume";

                const currentName = item.item
                    .trim()
                    .toLowerCase()
                    .replace(/é/g, "e");

                if (currentName === preferredName) {

                    existing.item = item.item;
                    existing.reason = item.reason;
                    existing.category = item.category;
                }
            }

            existing.packed = packed;
            existing.priority = priority;
        }
    }

    return Array.from(uniqueItems.values());
}



function calculateProgress(checklist, status) {

    const totalItems = checklist.length;

    const completedItems = checklist.filter(
        item => item.packed === true
    ).length;

    const essentialItems = checklist.filter(
        item => item.priority === "essential"
    );

    const completedEssentialItems = essentialItems.filter(
        item => item.packed === true
    ).length;

    const remainingEssentialItems = essentialItems.filter(
        item => item.packed === false
    );

    const remainingOptionalItems = checklist.filter(
        item =>
            item.priority === "optional" &&
            item.packed === false
    );

    const completionPercentage = totalItems === 0
        ? 0
        : Math.round((completedItems / totalItems) * 100);

    const checklistReady = status === "ready";

    const userReady =
        checklistReady &&
        totalItems > 0 &&
        remainingEssentialItems.length === 0;

    return {
        totalItems,
        completedItems,
        totalEssentialItems: essentialItems.length,
        completedEssentialItems,
        completionPercentage,
        checklistReady,
        userReady,

        remainingEssentialItems:
            remainingEssentialItems.map(item => item.item),

        remainingOptionalItems:
            remainingOptionalItems.map(item => item.item)
    };
}


function correctReply(replyText, progress) {

    const readinessPatterns = [
        /\byou(?: are|'re|’re) (?:all set|ready(?: to go)?|fully prepared)\b/i,
        /\byou(?: have|'ve|’ve) (?:packed everything|completed everything)\b/i,
        /\bnothing else (?:is needed|to pack)\b/i
    ];

    const prematureReadiness = readinessPatterns.some(
        pattern => pattern.test(replyText)
    );

    if (!progress.userReady && prematureReadiness) {

        // Remove sentences containing incorrect
        // readiness claims while preserving other advice.
        const sentences = replyText.match(/[^.!?]+[.!?]*/g) || [];

        const safeReply = sentences.filter(
            sentence => !readinessPatterns.some(
                pattern => pattern.test(sentence)
            )
        ).join("").trim();

        return safeReply ||
            "Please review your checklist. Preparation is not yet complete.";
    }

    return replyText;
}


function validateResponse(response, userMessages = []) {

    validateStructure(response);

    const checklist = removeDuplicates(
        response.checklist,
        response.journey,
        userMessages
    );

    const progress = calculateProgress(
        checklist,
        response.status
    );

    const replyText = correctReply(
        response.replyText,
        progress
    );

    return {
        ...response,
        replyText,
        checklist,
        progress
    };
}


module.exports = {
    validateResponse,
    calculateProgress
};