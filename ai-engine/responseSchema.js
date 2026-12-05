

const RESPONSE_SCHEMA = {
    type: "OBJECT",
    properties: {
        replyText: {
            type: "STRING"
        },

        status: {
            type: "STRING",
            enum: ["collecting_information", "ready"]
        },

        journey: {
            type: "OBJECT",
            properties: {
                destination: { type: "STRING" },
                purpose: { type: "STRING" },
                duration: { type: "STRING" }
            },
            required: [
                "destination",
                "purpose",
                "duration"
            ]
        },

        checklist: {
            type: "ARRAY",
            items: {
                type: "OBJECT",
                properties: {
                    item: { type: "STRING" },
                    category: { type: "STRING" },

                    priority: {
                        type: "STRING",
                        enum: ["essential", "optional"]
                    },

                    reason: { type: "STRING" },
                    packed: { type: "BOOLEAN" }
                },

                required: [
                    "item",
                    "category",
                    "priority",
                    "reason",
                    "packed"
                ]
            }
        }
    },

    required: [
        "replyText",
        "status",
        "journey",
        "checklist"
    ]
};

module.exports = RESPONSE_SCHEMA;
