
const readline = require("node:readline/promises");

const {
    createConversation,
    sendMessage
} = require("./conversation");

const rl = readline.createInterface({
    input: process.stdin,
    output: process.stdout
});


// Display preparation progress

function displayProgress(progress) {

    console.log("\nPreparation progress:");
    console.log("------------------------------");

    console.log(
        "Packed items: " +
        progress.completedItems +
        "/" +
        progress.totalItems
    );

    console.log(
        "Essential items completed: " +
        progress.completedEssentialItems +
        "/" +
        progress.totalEssentialItems
    );

    console.log(
        "Overall completion: " +
        progress.completionPercentage +
        "%"
    );

    const filled = Math.round(
        progress.completionPercentage / 5
    );

    const progressBar =
        "#".repeat(filled) +
        "-".repeat(20 - filled);

    console.log("[" + progressBar + "]");

    console.log(
        "Checklist ready: " +
        (progress.checklistReady ? "Yes" : "No")
    );

    console.log(
        "User ready: " +
        (progress.userReady ? "Yes" : "No")
    );


    // Display remaining essential items

    if (progress.remainingEssentialItems.length > 0) {

        console.log("\nRemaining essential items:");

        for (const item of progress.remainingEssentialItems) {
            console.log("- " + item);
        }
    }


    // Display remaining optional items

    if (progress.remainingOptionalItems.length > 0) {

        console.log("\nRemaining optional items:");

        for (const item of progress.remainingOptionalItems) {
            console.log("- " + item);
        }
    }


    // Display final readiness message

    if (progress.userReady) {

        console.log(
            "\nAll essential checklist items are completed!"
        );

    } else if (!progress.checklistReady) {

        console.log(
            "\nStill collecting journey information."
        );

    } else {

        console.log(
            "\nPreparation is not yet complete."
        );
    }

}


// Start the conversation

async function startChat() {

    const chat = createConversation();

    console.log("==============================");
    console.log("     Welcome to BeforeYouGo");
    console.log("==============================");
    console.log("Type 'exit' to end the conversation.");

    console.log(
        "\nAI: Hello! Where are you heading today?"
    );

    try {

        while (true) {

            const message = await rl.question("\nYou: ");

            if (message.trim().toLowerCase() === "exit") {

                console.log("AI: Have a safe journey!");
                break;
            }

            if (!message.trim()) {
                continue;
            }

            try {

                const response = await sendMessage(
                    chat,
                    message
                );


                // Display AI reply

                console.log(
                    "\nAI: " + response.replyText
                );


                // Display journey information

                console.log("\nJourney information:");
                console.log(response.journey);


                // Display checklist status

                console.log(
                    "\nStatus: " + response.status
                );


                // Display checklist

                if (response.checklist.length > 0) {

                    console.log(
                        "\nYour preparation checklist:"
                    );

                    console.table(response.checklist);
                }


                // Display validated progress

                if (response.progress) {

                    displayProgress(response.progress);
                }

            } catch (error) {

                console.error(
                    "\nAI Error: " + error.message
                );

                console.log(
                    "Please try again."
                );
            }
        }

    } finally {

        rl.close();
    }
}

startChat();
