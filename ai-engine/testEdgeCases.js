
const assert = require("node:assert/strict");

const {
    createConversation,
    sendMessage
} = require("./conversation");

const { validateResponse } = require("./validation");

const {
    getLocalPackingResponse
} = require("./localPacking");


function makeItem(name) {
    return {
        item: name,
        category: "Equipment",
        priority: "essential",
        reason: "Required for the activity",
        packed: false
    };
}


async function runTests() {

    const sessionA = createConversation();
    const sessionB = createConversation();

    sessionA.lastResponse = validateResponse({
        replyText: "University checklist",
        status: "ready",

        journey: {
            destination: "University",
            purpose: "Final exam",
            duration: "three hours"
        },

        checklist: [
            makeItem("Student ID"),
            makeItem("Approved calculator")
        ]
    });

    sessionB.lastResponse = validateResponse({
        replyText: "Camping checklist",
        status: "ready",

        journey: {
            destination: "Forest",
            purpose: "Camping",
            duration: "four nights"
        },

        checklist: [
            makeItem("Tent"),
            makeItem("Sleeping bag")
        ]
    });


    // Test 1: Independent sessions

    assert.notEqual(sessionA.history, sessionB.history);
    assert.notEqual(
        sessionA.lastResponse,
        sessionB.lastResponse
    );

    console.log("PASS: Independent sessions");


    // Test 2: Local packing and session isolation

    const packed = await sendMessage(
        sessionA,
        "I've packed my calculator."
    );

    assert.equal(packed.checklist[1].packed, true);
    assert.equal(packed.progress.completionPercentage, 50);

    assert.equal(
        sessionB.lastResponse.progress.completionPercentage,
        0
    );

    assert.equal(sessionB.history.length, 0);

    console.log("PASS: Packing does not affect other users");


    // Test 3: Conversation history synchronization

    assert.equal(sessionA.history.length, 2);

    const savedResponse = JSON.parse(
        sessionA.history[1].parts[0].text
    );

    assert.equal(savedResponse.checklist[1].packed, true);

    console.log("PASS: Local history synchronization");


    // Test 4: Needing an item is not packing it

    assert.equal(
        getLocalPackingResponse(
            sessionA,
            "I need my student ID."
        ),
        null
    );

    console.log("PASS: Requirements are not packing confirmations");


    // Test 5: Unknown item

    assert.equal(
        getLocalPackingResponse(
            sessionA,
            "I've packed my headphones."
        ),
        null
    );

    console.log("PASS: Unknown items delegated to AI");


    // Test 6: Complex packing statement

    assert.equal(
        getLocalPackingResponse(
            sessionA,
            "I've packed my calculator but not my student ID."
        ),
        null
    );

    console.log("PASS: Complex statements delegated to AI");


    // Test 7: Read-only readiness check

    const historyLength = sessionA.history.length;

    const readiness = await sendMessage(
        sessionA,
        "Am I ready to leave?"
    );

    assert.equal(readiness.progress.userReady, false);
    assert.equal(sessionA.history.length, historyLength);

    console.log("PASS: Local readiness verification");


    // Test 8: Empty user input

    await assert.rejects(
        () => sendMessage(sessionA, "   "),
        /Message cannot be empty/
    );

    console.log("PASS: Empty input rejected");


    // Test 9: Malformed AI response

    assert.throws(
        () => validateResponse({}),
        /Invalid/
    );

    console.log("PASS: Invalid AI response rejected");


    console.log("\nAll edge-case tests passed.");
}


runTests().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
