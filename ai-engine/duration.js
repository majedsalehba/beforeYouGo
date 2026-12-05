
function protectDuration(response, userMessage, previousResponse) {

    if (
        !response.journey ||
        typeof response.journey.duration !== "string"
    ) {
        return response;
    }

    const message = userMessage
        .toLowerCase()
        .replace(/’/g, "'")
        .trim()
        .replace(/[.!?]+$/, "");

    let duration = response.journey.duration;

    const quantity =
        "(?:\\d+(?:\\.\\d+)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fourteen)";

    const unit = "(?:minutes?|hours?|days?|nights?|weeks?|months?)";

    const durationPattern = new RegExp(
        "\\b" + quantity + "[- ]+" + unit + "\\b"
    );

    // Protect against invented one-day durations.

    const departureOnly =
        /\b(today|tomorrow|tonight)\b/.test(message);

    const hasDurationClue =
        durationPattern.test(message) ||
        /\b(overnight|day trip|full.day|half.day|until|return|from|between|weekend|all day)\b/.test(message);

    const assumedOneDay =
        /^(1 day|one day|24 hours?)$/i.test(duration.trim());

    if (
        !previousResponse &&
        departureOnly &&
        !hasDurationClue &&
        assumedOneDay
    ) {
        duration = "";
    }

    // Recognize direct duration confirmations.

    const directPattern = new RegExp(
        "^(?:(?:the|my) (?:exam|appointment|interview|trip|session|journey) (?:will last|lasts|will take|takes) |for )?(" +
        quantity + " " + unit + ")$"
    );

    const directMatch = message.match(directPattern);

    if (previousResponse && directMatch) {
        duration = directMatch[1];
    }

    // Preserve duration for straightforward
    // rescheduling statements.

    const rescheduled =
        /^(?:actually,\s*)?(?:my|the) (?:exam|appointment|interview|trip|session) (?:has been|was|is) (?:postponed|rescheduled|moved) (?:until|to) (?:tomorrow|next week|next month)$/.test(message);

    if (
        rescheduled &&
        previousResponse?.journey?.duration
    ) {
        duration = previousResponse.journey.duration;
    }

    return {
        ...response,

        journey: {
            ...response.journey,
            duration
        }
    };
}

module.exports = {
    protectDuration
};
