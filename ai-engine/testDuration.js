
const assert = require("node:assert/strict");

const { protectDuration } = require("./duration");

const response = {
    journey: {
        destination: "university",
        purpose: "final exam",
        duration: "1 day"
    }
};


// Test 1: Tomorrow is not a duration.

const test1 = protectDuration(
    response,
    "I'm going to university tomorrow for a final exam.",
    null
);

assert.equal(test1.journey.duration, "");

console.log("PASS: Departure date protection");


// Test 2: Explicit duration correction.

const test2 = protectDuration(
    response,
    "The exam will last three hours.",
    test1
);

assert.equal(test2.journey.duration, "three hours");

console.log("PASS: Explicit duration correction");


// Test 3: Preserve duration when postponed.

const test3 = protectDuration(
    response,
    "Actually, my exam has been postponed until next week.",
    test2
);

assert.equal(test3.journey.duration, "three hours");

console.log("PASS: Rescheduling protection");


// Test 4: Preserve a genuine one-day duration.

const test4 = protectDuration(
    response,
    "I'm going camping tomorrow for one day.",
    null
);

assert.equal(test4.journey.duration, "1 day");

console.log("PASS: Genuine duration preserved");

console.log("\nAll duration tests passed.");
