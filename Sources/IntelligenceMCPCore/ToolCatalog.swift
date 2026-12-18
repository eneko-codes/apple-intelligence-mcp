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
        [status, listLanguages, respond, respondWithSchema, countTokens, logFeedback]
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

    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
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
        "Number of rows to skip. A result that does not hold every row says, in its first lines, the offset to pass for the next page.",
        range: offsetRange, default: 0)

    private static let readPathHelp =
        "Absolute path, or one starting with ~, inside ~/Desktop, ~/Documents, ~/Code or ~/Downloads. Symlinks are followed and the file the link leads to must be inside one of those folders."

    private static let writePathHelp =
        "Absolute path, or one starting with ~, of a file that does not exist yet, inside an existing folder of ~/Downloads. An existing file is never overwritten."

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let generates = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false)

    private static let orientations = ImageOrientation.allCases.map(\.rawValue)
    private static let builtInTools = BuiltInTool.allCases.map(\.rawValue)

    private static let attachments = array(
        of: object(
            properties: [
                "imageURL": string("Image file to attach, at most \(SystemIntelligenceStore.largestImageBytes / 1_048_576) MiB, in a format ImageIO reads (PNG, JPEG, HEIC, TIFF, GIF or BMP). \(readPathHelp)"),
                "orientation": choice(
                    "CGImagePropertyOrientation case: the display orientation to apply before the model sees the image. Omit when the file carries its own.",
                    orientations),
                "label": string(
                    "Name that identifies this image to the built-in tools. Required on every attachment when tools is given."
                ),
            ], required: ["imageURL"]),
        "Images to include after the prompt text, in order, up to \(maximumAttachments). The model reads them together with the text.",
        maximum: maximumAttachments)

    private static let samplingMode = object(
        description:
            "How the next token is chosen: exactly one of greedy or random. Omit to let the system choose (GenerationOptions.samplingMode).",
        properties: [
            "greedy": boolean("true to always take the most likely token."),
            "random": object(
                description:
                    "Sample instead of always taking the most likely token: give exactly one of top and probabilityThreshold, and optionally seed.",
                properties: [
                    "top": integer(
                        "Sample among the k most likely tokens (GenerationOptions.SamplingMode.random(top:seed:)).",
                        range: topRange),
                    "probabilityThreshold": number(
                        "Sample among the tokens whose cumulative probability stays within this value (random(probabilityThreshold:seed:)).",
                        range: probabilityThresholdRange),
                    "seed": integer(
                        "Seed for the random choice. Best effort: the same seed does not guarantee the same text.",
                        range: 0...Int.max),
                ])
        ])

    private static var sharedProperties: [String: Value] {
        [
            "prompt": string(
                "What to ask the model, as a direct instruction of one to three paragraphs with one goal. A small on-device model follows short, specific prompts best; split large tasks over several calls. Text that is not yours to trust belongs here, never in instructions, which the model obeys before the prompt. At most \(maximumTextCharacters) characters."
            ),
            "instructions": string(
                "Session instructions: role, tone, language, rules. Trusted text only. For a locale other than US English, start with The person's locale is <identifier>. Not allowed together with transcript, which already holds its instructions."
            ),
            "attachments": attachments,
            "useCase": choice(
                "SystemLanguageModel.UseCase. contentTagging is tuned for topic, action, object and emotion tags and works best with a schema that limits the number of tags.",
                UseCase.allCases.map(\.rawValue), default: UseCase.general.rawValue),
            "samplingMode": samplingMode,
            "temperature": number(
                "GenerationOptions.temperature: lower is steadier, 1 adds no adjustment. Omit to let the system choose.",
                range: temperatureRange),
            "maximumResponseTokens": integer(
                "GenerationOptions.maximumResponseTokens: the longest response. The framework ends a longer response there without an error, so the text can stop mid-sentence. The prompt, the instructions and the response must together fit the context window that intelligence_status reports.",
                range: maximumResponseTokensRange, default: defaultMaximumResponseTokens),
            "tools": array(
                of: choice("A Vision tool the model may call.", builtInTools),
                "Built-in tools the model may call on the attached images: OCRTool reads text, BarcodeReaderTool reads barcodes and QR codes. Each costs context; give only what the task needs."
            ),
            "toolCallingMode": choice(
                "GenerationOptions.ToolCallingMode. required is not offered: it makes the model call tools without end.",
                ToolCallingChoice.allCases.map(\.rawValue)),
            "transcript": string(
                "Transcript file of an earlier call to continue, as written by transcriptDestination, at most \(SystemIntelligenceStore.largestTranscriptBytes / 1_048_576) MiB. \(readPathHelp)"
            ),
            "transcriptDestination": string(
                "Where to write this session's transcript as JSON, so a later call can continue it or report it. When transcript is given too, the new file holds the whole conversation so far, earlier turns included, so a continued conversation is saved under a new name and the earlier file stays as it was. A destination outside ~/Downloads is refused only after the response is generated: the response is returned with a notice that the transcript was not saved. \(writePathHelp)"
            ),
        ]
    }

    static let status = Tool(
        name: statusName,
        title: "Apple Intelligence model and folders",
        description: """
            Reads SystemLanguageModel.default: its availability, context size, variant and capabilities, and names the folders this server reaches. It opens no folder and asks no question of the model.

            Returns JSON: model (availability, unavailableReason, contextSize in tokens for input and output together, variant displayName, capabilities vision, guidedGeneration, reasoning and toolCalling, and runsOn), folders (each with path, access, which is read only or read and create new files, and privacy, whether macOS asks for permission on first use), ifMacOSRefuses (where to turn a folder on in System Settings) and binary, the path of this server.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "model")

    static let listLanguages = Tool(
        name: listLanguagesName,
        title: "Languages the on-device model supports",
        description: """
            Reads SystemLanguageModel.default.supportedLanguages, and with locale also asks supportsLocale for it, which is true for a locale close enough to a supported one such as en-AU and false for a language the model does not support at all.

            Returns \(defaultLanguageLimit) languages to a page sorted by maximal identifier, each with name (the language in English, such as Spanish (Spain)), maximalIdentifier, minimalIdentifier, languageCode, script and region, and with locale the answer supportsLocale.
            """,
        inputSchema: object(properties: [
            "locale": string("Locale identifier to test, for example es-ES or pt_BR."),
            "limit": integer(
                "Maximum number of languages in one page.", range: languageLimitRange,
                default: defaultLanguageLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "language")

    static let respond = Tool(
        name: respondName,
        title: "Ask the on-device model",
        description: """
            Prompts Apple's on-device language model (SystemLanguageModel) in a new session and streams the response. It never uses Private Cloud Compute and sends nothing off this Mac. Images from ~/Desktop, ~/Documents, ~/Code and ~/Downloads are attached after the prompt text; with tools the model may call Vision's OCRTool and BarcodeReaderTool on them. With transcriptDestination it also writes one new JSON file in ~/Downloads holding the session transcript. Generation stops after \(Int(generationBudget.components.seconds)) seconds.

            Returns JSON: content (the text), isComplete (false when the time limit stopped the response, true otherwise, a response ended by maximumResponseTokens included), usage (input and output totalTokenCount, cachedTokenCount, reasoningTokenCount, all in tokens) and transcript (the path written, or null). A line before it says when a transcript file was created.

            Refuses an unavailable model, a request beyond the context window, content the guardrails block, and a destination that already exists.
            """,
        inputSchema: object(
            properties: sharedProperties.merging([
                "guardrails": choice(
                    "SystemLanguageModel.Guardrails. permissiveContentTransformations lets the model work on sensitive source text, such as tagging or explaining it; it applies to text output only.",
                    GuardrailsChoice.allCases.map(\.rawValue), default: GuardrailsChoice.default.rawValue)
            ]) { first, _ in first }, required: ["prompt"]),
        annotations: generates, effect: .create, on: "response")

    private static let nodeReference: Value = .object(["$ref": .string("#/$defs/schemaNode")])

    private static let rootNode: Value = .object([
        "$ref": .string("#/$defs/schemaNode"),
        "description": .string(
            "The schema's root node: an object with exactly one key naming its kind (object, anyOfStrings, anyOfSchemas, arrayOf, type, referenceTo or null)."
        ),
    ])

    private static var schemaDefinitions: Value {
        let property = object(
            properties: [
                "name": string("Property name, used in the generated JSON. Properties are generated in the order given."),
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
                        "name": choice("The Swift type generated: String for text, Int for whole numbers, Bool for true or false, and Double, Float or Decimal for numbers with a fraction, Decimal keeping exact decimal digits as an amount of money needs.", ScalarKind.allCases.map(\.rawValue)),
                        "guides": object(
                            properties: [
                                "constant": string("String only: the one value."),
                                "anyOf": array(of: .object(["type": .string("string")]), "String only: the allowed values."),
                                "pattern": string(
                                    "String only: a regular expression. The model accepts only part of the syntax: \\d, \\w, groups and alternation work, bracket classes such as [A-Z] fail at generation."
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
                "referenceTo": string("Name of an object or choice type defined elsewhere in root or in dependencies; use it for recursion."),
                "null": boolean("true for a value that is always null."),
            ])
        return .object(["schemaNode": node])
    }

    static let respondWithSchema = Tool(
        name: respondWithSchemaName,
        title: "Ask the on-device model for structured output",
        description: """
            Prompts Apple's on-device language model (SystemLanguageModel) in a new session and streams a response constrained to a schema built from DynamicGenerationSchema nodes: the output always has that shape. It never uses Private Cloud Compute and sends nothing off this Mac. Images from ~/Desktop, ~/Documents, ~/Code and ~/Downloads are attached after the prompt text; with tools the model may call Vision's OCRTool and BarcodeReaderTool on them. With transcriptDestination it also writes one new JSON file in ~/Downloads holding the session transcript. Generation stops after \(Int(generationBudget.components.seconds)) seconds.

            A node is an object with exactly one key naming its kind: object, anyOfStrings, anyOfSchemas, arrayOf, type, referenceTo or null. Properties are generated in order, so put a reasoning property first when the model must think before it answers.

            Returns JSON: content (the generated value) when it is complete, uncut and valid JSON, otherwise jsonString (the text as far as it got, as a string), isComplete (false when the time limit stopped the response, true otherwise), usage (input and output totalTokenCount, cachedTokenCount, reasoningTokenCount, all in tokens) and transcript (the path written, or null). A line before it says when a transcript file was created.

            Refuses a schema Apple rejects (duplicate property, undefined reference, empty choices, a minimum above its maximum), an unavailable model, a request beyond the context window, content the guardrails block, a model refusal, which a schema cannot express as text, and a destination that already exists.
            """,
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object(
                sharedProperties.merging([
                    "root": rootNode,
                    "dependencies": array(
                        of: nodeReference,
                        "Named types that root refers to with referenceTo."),
                    "includeSchemaInPrompt": boolean(
                        "Whether the schema is also written into the prompt, which helps the model and costs context.",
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
        description: """
            Counts, with SystemLanguageModel.tokenCount(for:), the tokens that each given part would take of the context window: a prompt with its attachments, instructions, a schema, built-in tools or a transcript file. Each part is counted on its own, without the session's own overhead, so a real call uses more than the sum. It generates nothing.

            Returns JSON: contextSize (the tokens the window holds for input and output together) and, for each part given, prompt, instructions, schema, tools and transcript: its size in tokens.
            """,
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "prompt": string("Prompt text to count, with attachments when given."),
                "attachments": attachments,
                "instructions": string("Instructions text to count."),
                "root": rootNode,
                "dependencies": array(of: nodeReference, "Named types that root refers to with referenceTo."),
                "tools": array(
                    of: choice("A Vision tool.", builtInTools), "Built-in tools whose definitions to count."),
                "transcript": string("Transcript file to count, at most \(SystemIntelligenceStore.largestTranscriptBytes / 1_048_576) MiB. \(readPathHelp)"),
            ]),
            "additionalProperties": .bool(false),
            "$defs": schemaDefinitions,
        ]),
        annotations: readOnly, effect: .read, on: "token count")

    static let logFeedback = Tool(
        name: logFeedbackName,
        title: "Write a model feedback file",
        description: """
            Reads one transcript file and writes one new JSON file in ~/Downloads for Feedback Assistant: the transcript with the sentiment, the issues and the response you expected, as LanguageModelSession.logFeedbackAttachment produces it. It sends nothing; a person attaches the file to a report. The transcript holds every prompt, image and response of the session, so review it before it is shared. Never overwrites a file.

            Returns a sentence saying which file was created from which transcript, then JSON: feedbackDestination (the path written) and bytes (its size).

            Refuses a transcript file that is not a transcript an earlier call wrote, a destination that already exists, and a destination whose folder does not exist.
            """,
        inputSchema: object(
            properties: [
                "transcript": string("Transcript file to report, at most \(SystemIntelligenceStore.largestTranscriptBytes / 1_048_576) MiB. \(readPathHelp)"),
                "sentiment": choice(
                    "LanguageModelFeedback.Sentiment: the overall reaction.",
                    FeedbackSentiment.allCases.map(\.rawValue)),
                "issues": array(
                    of: object(
                        properties: [
                            "category": choice(
                                "LanguageModelFeedback.Issue.Category.", FeedbackCategory.allCases.map(\.rawValue)),
                            "explanation": string("What was wrong, in your own words."),
                        ], required: ["category"]),
                    "What went wrong, up to \(maximumIssues).", maximum: maximumIssues),
                "desiredResponseText": string("The text the model should have answered."),
                "desiredResponseContent": string(
                    "The structured answer the model should have given, as JSON text. Not allowed together with desiredResponseText."
                ),
                "feedbackDestination": string("Where to write the feedback file. \(writePathHelp)"),
            ], required: ["transcript", "feedbackDestination"]),
        annotations: generates, effect: .create, on: "feedback file")
}
