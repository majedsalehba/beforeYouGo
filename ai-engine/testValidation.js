
const assert = require("node:assert/strict");

const { validateResponse } = require("./validation");

function makeItem(name, packed = false) {
    return {
        item: name,
        category: "Documents",
        priority: "essential",
        reason: "Required for the interview",
        packed: packed
    };
}

const response = {
    replyText: "Here is your interview checklist.",
    status: "ready",

    journey: {
        destination: "Company office",
        purpose: "Software engineering internship interview",
        duration: ""
    },

    checklist: [
        makeItem("CV"),
        makeItem("Resume"),
        makeItem("Laptop", true),
        makeItem("Charger", true)
    ]
};


// Test 1: Semantic duplicate prevention

const result = validateResponse(response, [
    "They asked me to bring my CV and laptop."
]);

assert.equal(result.checklist.length, 3);
assert.equal(result.progress.completionPercentage, 67);
assert.equal(result.progress.userReady, false);

console.log("PASS: Semantic duplicate prevention");


// Test 2: Preserve separately requested documents

const separateDocuments = validateResponse(response, [
    "They requested both a CV and a separate resume."
]);

assert.equal(separateDocuments.checklist.length, 4);

console.log("PASS: Separate documents preserved");


// Test 3: Preserve independent equipment

assert.ok(
    result.checklist.some(item => item.item === "Laptop")
);

assert.ok(
    result.checklist.some(item => item.item === "Charger")
);

console.log("PASS: Independent equipment preserved");


// Test 4: Handle conflicting packed statuses

const conflict = validateResponse({
    ...response,

    checklist: [
        makeItem("Student ID", true),
        makeItem("Student ID card", false)
    ]
});

assert.equal(conflict.checklist.length, 1);
assert.equal(conflict.checklist[0].packed, false);
assert.equal(conflict.progress.userReady, false);

console.log("PASS: Conflicting packing status handled");


console.log("\nAll validation tests passed.");
