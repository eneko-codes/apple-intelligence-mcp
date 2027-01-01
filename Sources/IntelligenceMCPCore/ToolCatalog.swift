import Foundation

public enum ToolCatalog {

    public static let statusName = "intelligence_status"
    public static let listLanguagesName = "intelligence_list_languages"
    public static let respondName = "intelligence_respond"
    public static let respondWithSchemaName = "intelligence_respond_with_schema"
    public static let countTokensName = "intelligence_count_tokens"
    public static let logFeedbackName = "intelligence_log_feedback"

    public static let offsetRange = 0...10_000_000
    public static let languageLimitRange = 1...100
    public static let defaultLanguageLimit = 50
    public static let generationBudget = Duration.seconds(150)
    public static let callTimeout = Duration.seconds(185)

    public static let maximumResponseTokensRange = 1...4096
    public static let defaultMaximumResponseTokens = 1024
    public static let temperatureRange = 0.0...1.0
    public static let topRange = 1...100_000
    public static let probabilityThresholdRange = 0.0...1.0
    public static let maximumAttachments = 8
    public static let maximumIssues = 20
    public static let maximumTextCharacters = 200_000

    public static func all() -> [Tool] {
        [
            ChosenFolders.tool(prefix: "intelligence"),
            status, listLanguages, respond, respondWithSchema, countTokens, logFeedback,
        ]
    }

    private static func object(description: String? = nil, properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
            "additionalProperties": .bool(false),
        ]
        if let description { schema["description"] = .string(description) }
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        return .object(schema)
    }

    private static func string(_ description: String, maxLength: Int? = nil) -> Value {
        var schema: [String: Value] = ["type": .string("string"), "description": .string(description)]
        if let maxLength { schema["maxLength"] = .int(maxLength) }
        return .object(schema)
    }

    private static func boolean(_ description: String, default defaultValue: Bool? = nil) -> Value {
        var schema: [String: Value] = ["type": .string("boolean"), "description": .string(description)]
        if let defaultValue { schema["default"] = .bool(defaultValue) }
        return .object(schema)
    }

    private static func choice(_ description: String, _ values: [String], default defaultValue: String? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("string"), "enum": .array(values.map { .string($0) }),
            "description": .string(description),
        ]
        if let defaultValue { schema["default"] = .string(defaultValue) }
        return .object(schema)
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default defaultValue: Int? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
        ]
        if let defaultValue { schema["default"] = .int(defaultValue) }
        return .object(schema)
    }

    private static func number(_ description: String, range: ClosedRange<Double>) -> Value {
        .object([
            "type": .string("number"), "description": .string(description),
            "minimum": .double(range.lowerBound), "maximum": .double(range.upperBound),
        ])
    }

    private static func array(of items: Value, _ description: String, maximum: Int? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("array"), "items": items, "description": .string(description),
        ]
        if let maximum { schema["maxItems"] = .int(maximum) }
        return .object(schema)
    }

    private static let offset = integer(
        "Rows to skip.",
        range: offsetRange, default: 0)

    private static let readPathHelp = "Absolute path, or one starting with ~."

    private static let writePathHelp = "Absolute path, or one starting with ~, of a new file."

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let generates = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false)

    private static let orientations = ImageOrientation.allCases.map(\.rawValue)
    private static let builtInTools = BuiltInTool.allCases.map(\.rawValue)

    private static let attachments = array(
        of: object(
            properties: [
                "imageURL": string("Image file to attach. \(readPathHelp)"),
                "orientation": choice(
                    "Display orientation to apply to the image.",
                    orientations),
                "label": string(
                    "Name that identifies this image to the built-in tools."
                ),
            ], required: ["imageURL"]),
        "Images the model reads with the prompt.",
        maximum: maximumAttachments)

    private static let samplingMode = object(
        description:
            "How the next token is chosen: greedy or random.",
        properties: [
            "greedy": boolean("true to always take the most likely token."),
            "random": object(
                description:
                    "Random sampling, with top or probabilityThreshold and optionally seed.",
                properties: [
                    "top": integer(
                        "Sample among this many most likely tokens.",
                        range: topRange),
                    "probabilityThreshold": number(
                        "Sample among tokens up to this cumulative probability.",
                        range: probabilityThresholdRange),
                    "seed": integer(
                        "Seed for the random choice.",
                        range: 0...Int.max),
                ])
        ])

    private static var sharedProperties: [String: Value] {
        [
            "prompt": string(
                "What to ask the model.", maxLength: maximumTextCharacters
            ),
            "instructions": string(
                "Session instructions: role, tone, language, rules."
            ),
            "attachments": attachments,
            "useCase": choice(
                "Model use case.",
                UseCase.allCases.map(\.rawValue), default: UseCase.general.rawValue),
            "samplingMode": samplingMode,
            "temperature": number(
                "Sampling temperature.",
                range: temperatureRange),
            "maximumResponseTokens": integer(
                "Most tokens the response may have.",
                range: maximumResponseTokensRange, default: defaultMaximumResponseTokens),
            "tools": array(
                of: choice("A Vision tool the model may call.", builtInTools),
                "Built-in tools the model may call on the attached images."
            ),
            "toolCallingMode": choice(
                "Whether the model may call tools.",
                ToolCallingChoice.allCases.map(\.rawValue)),
            "transcript": string(
                "Transcript file of an earlier call to continue. \(readPathHelp)"
            ),
            "transcriptDestination": string(
                "Where to write this session's transcript as JSON. \(writePathHelp)"
            ),
        ]
    }

    static let status = Tool(
        name: statusName,
        title: "Apple Intelligence model and folders",
        description: "Shows whether the on-device model is available, its context size and capabilities, and the chosen folders.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "model")

    static let listLanguages = Tool(
        name: listLanguagesName,
        title: "Languages the on-device model supports",
        description: "Lists the languages the on-device model supports, and whether it supports a given locale.",
        inputSchema: object(properties: [
            "locale": string("Locale identifier to test."),
            "limit": integer(
                "Languages to list.", range: languageLimitRange,
                default: defaultLanguageLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "language")

    static let respond = Tool(
        name: respondName,
        title: "Ask the on-device model",
        description: "Asks the on-device language model a prompt, with optional images, and gets its response.",
        inputSchema: object(
            properties: sharedProperties.merging([
                "guardrails": choice(
                    "Content guardrails to apply.",
                    GuardrailsChoice.allCases.map(\.rawValue), default: GuardrailsChoice.default.rawValue)
            ]) { first, _ in first }, required: ["prompt"]),
        annotations: generates, effect: .create, on: "response")

    private static let nodeReference: Value = .object(["$ref": .string("#/$defs/schemaNode")])

    private static let rootNode: Value = .object([
        "$ref": .string("#/$defs/schemaNode"),
        "description": .string(
            "The schema's root node, an object with one key naming its kind."
        ),
    ])

    private static var schemaDefinitions: Value {
        let property = object(
            properties: [
                "name": string("Property name in the generated JSON."),
                "description": string("Short description for the model."),
                "schema": nodeReference,
                "isOptional": boolean("true when the model may leave the property out.", default: false),
            ], required: ["name", "schema"])
        let node = object(
            properties: [
                "object": object(
                    properties: [
                        "name": string("Name of this object type."),
                        "description": string("Short description for the model."),
                        "representNilExplicitlyInGeneratedContent": boolean(
                            "true to write absent optional properties as null.", default: false),
                        "properties": array(of: property, "The object's properties."),
                    ], required: ["name", "properties"]),
                "anyOfStrings": object(
                    properties: [
                        "name": string("Name of this choice type."),
                        "description": string("Short description for the model."),
                        "choices": array(of: .object(["type": .string("string")]), "The allowed strings."),
                    ], required: ["name", "choices"]),
                "anyOfSchemas": object(
                    properties: [
                        "name": string("Name of this choice type."),
                        "description": string("Short description for the model."),
                        "choices": array(of: nodeReference, "The schemas the value may take; give each a name."),
                    ], required: ["name", "choices"]),
                "arrayOf": object(
                    properties: [
                        "itemSchema": nodeReference,
                        "minimumElements": integer("Fewest elements.", range: SchemaParser.elementRange),
                        "maximumElements": integer("Most elements.", range: SchemaParser.elementRange),
                    ], required: ["itemSchema"]),
                "type": object(
                    properties: [
                        "name": choice("The Swift type generated.", ScalarKind.allCases.map(\.rawValue)),
                        "guides": object(
                            properties: [
                                "constant": string("String only: the one value."),
                                "anyOf": array(of: .object(["type": .string("string")]), "String only: the allowed values."),
                                "pattern": string(
                                    "String only: a regular expression."
                                ),
                                "minimum": .object([
                                    "type": .string("number"),
                                    "description": .string("Int, Double, Float or Decimal: the lowest value."),
                                ]),
                                "maximum": .object([
                                    "type": .string("number"),
                                    "description": .string("Int, Double, Float or Decimal: the highest value."),
                                ]),
                                "range": object(properties: [
                                    "lowerBound": .object(["type": .string("number")]),
                                    "upperBound": .object(["type": .string("number")]),
                                ]),
                            ])
                    ], required: ["name"]),
                "referenceTo": string("Name of an object or choice type defined elsewhere in the schema."),
                "null": boolean("true for a value that is always null."),
            ])
        return .object(["schemaNode": node])
    }

    static let respondWithSchema = Tool(
        name: respondWithSchemaName,
        title: "Ask the on-device model for structured output",
        description: "Asks the on-device language model a prompt and gets a response that follows a schema.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object(
                sharedProperties.merging([
                    "root": rootNode,
                    "dependencies": array(
                        of: nodeReference,
                        "Named types that root refers to."),
                    "includeSchemaInPrompt": boolean(
                        "Whether the schema is also written into the prompt.",
                        default: true),
                ]) { first, _ in first }),
            "required": .array([.string("prompt"), .string("root")]),
            "additionalProperties": .bool(false),
            "$defs": schemaDefinitions,
        ]),
        annotations: generates, effect: .create, on: "response")

    static let countTokens = Tool(
        name: countTokensName,
        title: "Count tokens",
        description: "Counts the tokens that a prompt, instructions, a schema, tools or a transcript file would take of the context window.",
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "prompt": string("Prompt text to count, with attachments when given."),
                "attachments": attachments,
                "instructions": string("Instructions text to count."),
                "root": rootNode,
                "dependencies": array(of: nodeReference, "Named types that root refers to."),
                "tools": array(
                    of: choice("A Vision tool.", builtInTools), "Built-in tools whose definitions to count."),
                "transcript": string("Transcript file to count. \(readPathHelp)"),
            ]),
            "additionalProperties": .bool(false),
            "$defs": schemaDefinitions,
        ]),
        annotations: readOnly, effect: .read, on: "token count")

    static let logFeedback = Tool(
        name: logFeedbackName,
        title: "Write a model feedback file",
        description: "Writes a feedback file for Feedback Assistant from a transcript file, a sentiment and the issues found.",
        inputSchema: object(
            properties: [
                "transcript": string("Transcript file to report. \(readPathHelp)"),
                "sentiment": choice(
                    "Overall reaction to the response.",
                    FeedbackSentiment.allCases.map(\.rawValue)),
                "issues": array(
                    of: object(
                        properties: [
                            "category": choice(
                                "Kind of issue.", FeedbackCategory.allCases.map(\.rawValue)),
                            "explanation": string("What was wrong, in your own words."),
                        ], required: ["category"]),
                    "What went wrong.", maximum: maximumIssues),
                "desiredResponseText": string("The text the model should have answered."),
                "desiredResponseContent": string(
                    "The structured answer the model should have given, as JSON text."
                ),
                "feedbackDestination": string("Where to write the feedback file. \(writePathHelp)"),
            ], required: ["transcript", "feedbackDestination"]),
        annotations: generates, effect: .create, on: "feedback file")
}
