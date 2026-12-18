import Foundation

public struct ModelStatus: Sendable, Equatable {
    public var isAvailable: Bool
    public var unavailableReason: String?
    public var contextSize: Int?
    public var variantDisplayName: String?
    public var capabilities: [String: Bool]

    public init(
        isAvailable: Bool, unavailableReason: String? = nil, contextSize: Int? = nil,
        variantDisplayName: String? = nil, capabilities: [String: Bool] = [:]
    ) {
        self.isAvailable = isAvailable
        self.unavailableReason = unavailableReason
        self.contextSize = contextSize
        self.variantDisplayName = variantDisplayName
        self.capabilities = capabilities
    }
}

public struct LanguageRecord: Sendable, Equatable {
    public let maximalIdentifier: String
    public let minimalIdentifier: String
    public let languageCode: String?
    public let script: String?
    public let region: String?

    public var englishName: String {
        let identifier = [languageCode, region].compactMap { $0 }.joined(separator: "-")
        return Locale(identifier: "en").localizedString(forIdentifier: identifier) ?? maximalIdentifier
    }

    public init(
        maximalIdentifier: String, minimalIdentifier: String, languageCode: String?,
        script: String?, region: String?
    ) {
        self.maximalIdentifier = maximalIdentifier
        self.minimalIdentifier = minimalIdentifier
        self.languageCode = languageCode
        self.script = script
        self.region = region
    }
}

public enum ImageOrientation: String, Sendable, CaseIterable {
    case up, upMirrored, down, downMirrored, leftMirrored, right, rightMirrored, left
}

public enum BuiltInTool: String, Sendable, CaseIterable {
    case ocr = "OCRTool"
    case barcodeReader = "BarcodeReaderTool"
}

public enum UseCase: String, Sendable, CaseIterable {
    case general
    case contentTagging
}

public enum GuardrailsChoice: String, Sendable, CaseIterable {
    case `default`
    case permissiveContentTransformations
}

public enum ToolCallingChoice: String, Sendable, CaseIterable {
    case allowed
    case disallowed
}

public enum SamplingChoice: Sendable, Equatable {
    case greedy
    case top(Int, seed: UInt64?)
    case probabilityThreshold(Double, seed: UInt64?)
}

public struct GenerationSettings: Sendable, Equatable {
    public var useCase: UseCase = .general
    public var guardrails: GuardrailsChoice = .default
    public var sampling: SamplingChoice?
    public var temperature: Double?
    public var maximumResponseTokens: Int?
    public var toolCallingMode: ToolCallingChoice?

    public init() {}
}

public struct ImageInput: Sendable, Equatable {
    public let image: ScopedPath
    public let orientation: ImageOrientation?
    public let label: String?

    public init(image: ScopedPath, orientation: ImageOrientation?, label: String?) {
        self.image = image
        self.orientation = orientation
        self.label = label
    }
}

public struct PromptInput: Sendable, Equatable {
    public let text: String
    public let images: [ImageInput]

    public init(text: String, images: [ImageInput]) {
        self.text = text
        self.images = images
    }
}

public struct Conversation: Sendable, Equatable {
    public var instructions: String?
    public var transcript: ScopedPath?
    public var tools: [BuiltInTool] = []

    public init(instructions: String? = nil, transcript: ScopedPath? = nil, tools: [BuiltInTool] = []) {
        self.instructions = instructions
        self.transcript = transcript
        self.tools = tools
    }
}

public struct TextRequest: Sendable, Equatable {
    public let prompt: PromptInput
    public let conversation: Conversation
    public let settings: GenerationSettings
    public let transcriptDestination: ScopedPath?

    public init(
        prompt: PromptInput, conversation: Conversation, settings: GenerationSettings,
        transcriptDestination: ScopedPath?
    ) {
        self.prompt = prompt
        self.conversation = conversation
        self.settings = settings
        self.transcriptDestination = transcriptDestination
    }
}

public struct SchemaRequest: Sendable, Equatable {
    public let prompt: PromptInput
    public let conversation: Conversation
    public let settings: GenerationSettings
    public let schema: SchemaDefinition
    public let includeSchemaInPrompt: Bool
    public let transcriptDestination: ScopedPath?

    public init(
        prompt: PromptInput, conversation: Conversation, settings: GenerationSettings,
        schema: SchemaDefinition, includeSchemaInPrompt: Bool, transcriptDestination: ScopedPath?
    ) {
        self.prompt = prompt
        self.conversation = conversation
        self.settings = settings
        self.schema = schema
        self.includeSchemaInPrompt = includeSchemaInPrompt
        self.transcriptDestination = transcriptDestination
    }
}

public struct UsageRecord: Sendable, Equatable {
    public var inputTokens: Int
    public var cachedInputTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int

    public init(inputTokens: Int = 0, cachedInputTokens: Int = 0, outputTokens: Int = 0, reasoningTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
    }
}

public struct GenerationResult: Sendable, Equatable {
    public let text: String
    public let isComplete: Bool
    public let reachedTimeLimit: Bool
    public let usage: UsageRecord
    public let transcriptPath: String?
    public let transcriptNotSaved: String?

    public init(
        text: String, isComplete: Bool, reachedTimeLimit: Bool, usage: UsageRecord,
        transcriptPath: String?, transcriptNotSaved: String? = nil
    ) {
        self.text = text
        self.isComplete = isComplete
        self.reachedTimeLimit = reachedTimeLimit
        self.usage = usage
        self.transcriptPath = transcriptPath
        self.transcriptNotSaved = transcriptNotSaved
    }
}

public struct TokenCountRequest: Sendable, Equatable {
    public var prompt: PromptInput?
    public var instructions: String?
    public var schema: SchemaDefinition?
    public var tools: [BuiltInTool]?
    public var transcript: ScopedPath?

    public init(
        prompt: PromptInput? = nil, instructions: String? = nil, schema: SchemaDefinition? = nil,
        tools: [BuiltInTool]? = nil, transcript: ScopedPath? = nil
    ) {
        self.prompt = prompt
        self.instructions = instructions
        self.schema = schema
        self.tools = tools
        self.transcript = transcript
    }
}

public struct TokenCounts: Sendable, Equatable {
    public var prompt: Int?
    public var instructions: Int?
    public var schema: Int?
    public var tools: Int?
    public var transcript: Int?

    public init(prompt: Int? = nil, instructions: Int? = nil, schema: Int? = nil, tools: Int? = nil, transcript: Int? = nil) {
        self.prompt = prompt
        self.instructions = instructions
        self.schema = schema
        self.tools = tools
        self.transcript = transcript
    }
}

public enum FeedbackSentiment: String, Sendable, CaseIterable {
    case positive, negative, neutral
}

public enum FeedbackCategory: String, Sendable, CaseIterable {
    case unhelpful, tooVerbose, didNotFollowInstructions, incorrect, stereotypeOrBias
    case suggestiveOrSexual, vulgarOrOffensive, triggeredGuardrailUnexpectedly
}

public struct FeedbackIssue: Sendable, Equatable {
    public let category: FeedbackCategory
    public let explanation: String?

    public init(category: FeedbackCategory, explanation: String?) {
        self.category = category
        self.explanation = explanation
    }
}

public enum DesiredResponse: Sendable, Equatable {
    case text(String)
    case contentJSON(String)
}

public struct FeedbackRequest: Sendable, Equatable {
    public let transcript: ScopedPath
    public let sentiment: FeedbackSentiment?
    public let issues: [FeedbackIssue]
    public let desiredResponse: DesiredResponse?
    public let destination: ScopedPath

    public init(
        transcript: ScopedPath, sentiment: FeedbackSentiment?, issues: [FeedbackIssue],
        desiredResponse: DesiredResponse?, destination: ScopedPath
    ) {
        self.transcript = transcript
        self.sentiment = sentiment
        self.issues = issues
        self.desiredResponse = desiredResponse
        self.destination = destination
    }
}

public struct FeedbackReceipt: Sendable, Equatable {
    public let path: String
    public let bytes: Int

    public init(path: String, bytes: Int) {
        self.path = path
        self.bytes = bytes
    }
}
