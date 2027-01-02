import Foundation

struct Answer: Sendable {
    let text: String
    let objects: [TouchedObject]
    var count: Int?

    init(_ text: String, objects: [TouchedObject], count: Int? = nil) {
        self.text = text
        self.objects = objects
        self.count = count
    }
}

public struct IntelligenceTools: ToolHandler {
    private let store: any IntelligenceStore
    private let scope: PathScope
    private let folders: ChosenFolders
    private let timeout: Duration
    private let generationBudget: Duration

    public init(
        store: any IntelligenceStore, resolver: any PathResolver = SystemPathResolver(),
        folders: ChosenFolders = .shared,
        timeout: Duration = ToolCatalog.callTimeout,
        generationBudget: Duration = ToolCatalog.generationBudget
    ) {
        self.store = store
        self.scope = PathScope(resolver: resolver)
        self.folders = folders
        self.timeout = timeout
        self.generationBudget = generationBudget
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let trail = FinderAlias.Trail()
        let outcome = await FinderAlias.$trail.withValue(trail) {
            await ToolStandard.$noticesAddedLater.withValue({ trail.notices }) {
                await Deadline.run(within: timeout) {
                    do {
                        return Result<Answer, any Error>.success(try await run(parameters))
                    } catch {
                        return .failure(error)
                    }
                }
            }
        }
        switch outcome {
        case .success(let answer)?:
            return ToolOutput(
                text: ToolStandard.withNotices(trail.notices, answer.text), objects: answer.objects, count: answer.count)
        case .failure(let error)?:
            return failure(error, call: parameters, since: started, notices: trail.notices)
        case nil:
            return failure(
                ToolError.timedOut(seconds: Int(timeout.components.seconds)), call: parameters, since: started,
                notices: trail.notices)
        }
    }

    private func failure(
        _ error: any Error, call: ToolCall, since started: ContinuousClock.Instant, notices: [String]
    ) -> ToolOutput {
        Diagnostics.toolFailed(call.name, error: error, since: started)
        let reported = error as? ToolError ?? ToolError.storeFailure(error.localizedDescription)
        return ToolOutput(
            failure: Diagnostics.kind(of: reported), text: ToolStandard.withNotices(notices, reported.message),
            objects: Self.objects(of: call))
    }

    static let requestKinds: [String: String] = [
        ToolCatalog.respondName: "Text request",
        ToolCatalog.respondWithSchemaName: "Schema request",
        ToolCatalog.countTokensName: "Token count request",
    ]

    static let pathArguments: Set<String> = ["imageURL", "transcript", "transcriptDestination", "feedbackDestination"]

    static func objects(of call: ToolCall) -> [TouchedObject] {
        var found = requestKinds[call.name].map { [TouchedObject(name: $0)] } ?? []
        found += files(in: call.arguments)
        return found
    }

    static func files(in arguments: [String: Value]?, depth: Int = 0) -> [TouchedObject] {
        guard depth < 4 else { return [] }
        var found: [TouchedObject] = []
        for (name, value) in (arguments ?? [:]).sorted(by: { $0.key < $1.key }) {
            switch value {
            case .string(let text) where pathArguments.contains(name):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let path = URL(fileURLWithPath: UserHome.expandingTilde(in: trimmed)).standardizedFileURL.path
                found.append(TouchedObject(name: URL(fileURLWithPath: path).lastPathComponent, identifier: path))
            case .object:
                found += files(in: value.objectValue, depth: depth + 1)
            case .array(let items):
                for item in items { found += files(in: item.objectValue, depth: depth + 1) }
            default:
                continue
            }
        }
        var seen: Set<String> = []
        return found.filter { seen.insert($0.identifier ?? $0.name).inserted }
    }

    private func run(_ parameters: ToolCall) async throws -> Answer {
        let arguments = Arguments(parameters.arguments)
        let objects = Self.objects(of: parameters)
        let text: String
        switch parameters.name {
        case ToolCatalog.statusName:
            return Answer(try status(arguments), objects: [])
        case ToolCatalog.listLanguagesName:
            return try listLanguages(arguments)
        case ToolCatalog.respondName: text = try await respond(arguments)
        case ToolCatalog.respondWithSchemaName: text = try await respondWithSchema(arguments)
        case ToolCatalog.countTokensName: text = try await countTokens(arguments)
        case ToolCatalog.logFeedbackName: text = try await logFeedback(arguments)
        default: throw ToolError.unknownTool(parameters.name)
        }
        return Answer(text, objects: objects)
    }

    private func status(_ arguments: Arguments) throws -> String {
        try arguments.allowOnly([])
        return Format.status(store.status(), folders: folders, binaryPath: Self.binaryPath)
    }

    private func listLanguages(_ arguments: Arguments) throws -> Answer {
        try arguments.allowOnly(["locale", "limit", "offset"])
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultLanguageLimit, limits: ToolCatalog.languageLimitRange)
        let identifier = try arguments.fields.nonEmptyString("locale")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let locale = identifier.map { (identifier: $0, supported: store.supportsLocale(identifier: $0)) }
        let languages = store.supportedLanguages()
        let text = ToolStandard.page(
            of: languages, limit: page.limit, offset: page.offset, things: "languages",
            notices: arguments.notices
        ) { Format.languages($0, locale: locale) }
        let shown = languages.dropFirst(page.offset).prefix(page.limit)
        return Answer(
            text,
            objects: shown.map {
                TouchedObject(name: $0.englishName, identifier: $0.maximalIdentifier)
            }, count: shown.count)
    }

    private func respond(_ arguments: Arguments) async throws -> String {
        try arguments.allowOnly(
            [
                "prompt", "instructions", "attachments", "useCase", "guardrails", "samplingMode",
                "temperature", "maximumResponseTokens", "tools", "toolCallingMode", "transcript",
                "transcriptDestination",
            ])
        let generation = try parseGeneration(arguments)
        var settings = generation.settings
        settings.guardrails =
            try arguments.fields.choice("guardrails", as: GuardrailsChoice.self) ?? .default
        let result = try await store.respond(
            TextRequest(
                prompt: generation.prompt, conversation: generation.conversation, settings: settings,
                transcriptDestination: generation.destination), budget: generationBudget)
        return render(result, arguments: arguments, settings: settings, structured: false)
    }

    private func respondWithSchema(_ arguments: Arguments) async throws -> String {
        try arguments.allowOnly(
            [
                "prompt", "instructions", "attachments", "useCase", "samplingMode", "temperature",
                "maximumResponseTokens", "tools", "toolCallingMode", "transcript",
                "transcriptDestination", "root", "dependencies", "includeSchemaInPrompt",
            ])
        let generation = try parseGeneration(arguments)
        var schemaNotices: [String] = []
        let schema = try SchemaParser.definition(from: arguments.fields, notices: &schemaNotices)
        schemaNotices.forEach(arguments.append)
        let result = try await store.respond(
            SchemaRequest(
                prompt: generation.prompt, conversation: generation.conversation,
                settings: generation.settings, schema: schema,
                includeSchemaInPrompt: try arguments.fields.bool("includeSchemaInPrompt") ?? true,
                transcriptDestination: generation.destination), budget: generationBudget)
        return render(result, arguments: arguments, settings: generation.settings, structured: true)
    }

    private func countTokens(_ arguments: Arguments) async throws -> String {
        try arguments.allowOnly(
            [
                "prompt", "attachments", "instructions", "root", "dependencies", "tools",
                "transcript",
            ])
        let fields = arguments.fields
        var request = TokenCountRequest()
        if let text = try fields.nonEmptyString("prompt") {
            try checkLength(text, argument: "prompt")
            request.prompt = PromptInput(
                text: text, images: try parseAttachments(fields, requireLabels: false))
        } else if fields.has("attachments") {
            throw ToolError.badArgument(name: "attachments", reason: "they are counted with a prompt; give prompt too")
        }
        if let text = try fields.nonEmptyString("instructions") {
            try checkLength(text, argument: "instructions")
            request.instructions = text
        }
        if fields.has("root") {
            var schemaNotices: [String] = []
            request.schema = try SchemaParser.definition(from: fields, notices: &schemaNotices)
            schemaNotices.forEach(arguments.append)
        } else if fields.has("dependencies") {
            throw ToolError.badArgument(name: "dependencies", reason: "they are counted with root; give root too")
        }
        if let tools = try parseTools(fields) { request.tools = tools }
        if let path = try fields.nonEmptyString("transcript") {
            request.transcript = try scope.resolveForReading(path, argument: "transcript")
        }
        guard
            request.prompt != nil || request.instructions != nil || request.schema != nil
                || request.tools != nil || request.transcript != nil
        else {
            throw ToolError.badArgument(
                name: "prompt",
                reason: "give at least one of prompt, instructions, root, tools or transcript")
        }
        let counts = try await store.countTokens(request)
        return ToolStandard.withNotices(
            arguments.notices,
            Format.tokenCounts(counts, contextSize: store.status().contextSize))
    }

    private func logFeedback(_ arguments: Arguments) async throws -> String {
        try arguments.allowOnly(
            [
                "transcript", "sentiment", "issues", "desiredResponseText", "desiredResponseContent",
                "feedbackDestination",
            ])
        let fields = arguments.fields
        let transcript = try scope.resolveForReading(
            try fields.requiredString("transcript"), argument: "transcript")
        let destination = try scope.resolveNewFile(
            try fields.requiredString("feedbackDestination"), argument: "feedbackDestination")
        let issueFields = try fields.objects("issues") ?? []
        guard issueFields.count <= ToolCatalog.maximumIssues else {
            throw ToolError.badArgument(
                name: "issues",
                reason: "it has \(issueFields.count) issues; at most \(ToolCatalog.maximumIssues) are accepted")
        }
        let issues = try issueFields.map { issue -> FeedbackIssue in
            try issue.allowOnly(["category", "explanation"])
            guard let category = try issue.choice("category", as: FeedbackCategory.self) else {
                throw ToolError.missingArgument(issue.name("category"))
            }
            return FeedbackIssue(category: category, explanation: try issue.nonEmptyString("explanation"))
        }
        let text = try fields.nonEmptyString("desiredResponseText")
        let content = try fields.nonEmptyString("desiredResponseContent")
        if text != nil, content != nil {
            throw ToolError.badArgument(
                name: "desiredResponseContent", reason: "give either desiredResponseText or desiredResponseContent, not both")
        }
        let desired: DesiredResponse? =
            if let text { .text(text) } else if let content { .contentJSON(content) } else { nil }
        let receipt = try await store.logFeedback(
            FeedbackRequest(
                transcript: transcript, sentiment: try fields.choice("sentiment", as: FeedbackSentiment.self),
                issues: issues, desiredResponse: desired, destination: destination))
        return ToolStandard.withNotices(arguments.notices, Format.feedback(receipt, transcript: transcript.path))
    }

    private struct ParsedGeneration {
        let prompt: PromptInput
        let conversation: Conversation
        let settings: GenerationSettings
        let destination: ScopedPath?
    }

    private func parseGeneration(_ arguments: Arguments) throws -> ParsedGeneration {
        let fields = arguments.fields
        let text = try fields.requiredString("prompt")
        try checkLength(text, argument: "prompt")
        let tools = try parseTools(fields) ?? []
        let images = try parseAttachments(fields, requireLabels: !tools.isEmpty)

        var conversation = Conversation(tools: tools)
        if let instructions = try fields.nonEmptyString("instructions") {
            try checkLength(instructions, argument: "instructions")
            conversation.instructions = instructions
        }
        if let path = try fields.nonEmptyString("transcript") {
            guard conversation.instructions == nil else {
                throw ToolError.badArgument(
                    name: "instructions",
                    reason: "a transcript already holds its instructions; leave instructions out when continuing one")
            }
            conversation.transcript = try scope.resolveForReading(path, argument: "transcript")
        }

        var settings = GenerationSettings()
        settings.useCase = try fields.choice("useCase", as: UseCase.self) ?? .general
        settings.sampling = try parseSampling(arguments)
        settings.temperature = try arguments.optionalDouble("temperature", in: ToolCatalog.temperatureRange)
        settings.maximumResponseTokens =
            try arguments.optionalInt("maximumResponseTokens", in: ToolCatalog.maximumResponseTokensRange)
            ?? ToolCatalog.defaultMaximumResponseTokens
        settings.toolCallingMode = try fields.choice("toolCallingMode", as: ToolCallingChoice.self)

        let destination = try fields.nonEmptyString("transcriptDestination").map {
            try scope.resolveNewFile($0, argument: "transcriptDestination")
        }
        return ParsedGeneration(
            prompt: PromptInput(text: text, images: images), conversation: conversation,
            settings: settings, destination: destination)
    }

    private func checkLength(_ text: String, argument: String) throws {
        guard text.count <= ToolCatalog.maximumTextCharacters else {
            throw ToolError.badArgument(
                name: argument,
                reason: "it has \(text.count) characters; at most \(ToolCatalog.maximumTextCharacters) are accepted")
        }
    }

    private func parseTools(_ fields: Fields) throws -> [BuiltInTool]? {
        guard let tools = try fields.choices("tools", as: BuiltInTool.self) else { return nil }
        guard !tools.isEmpty else { throw ToolError.badArgument(name: "tools", reason: "it is empty") }
        guard Set(tools).count == tools.count else {
            throw ToolError.badArgument(name: "tools", reason: "a tool is named twice")
        }
        return tools
    }

    private func parseAttachments(_ fields: Fields, requireLabels: Bool) throws -> [ImageInput] {
        let entries = try fields.objects("attachments") ?? []
        guard entries.count <= ToolCatalog.maximumAttachments else {
            throw ToolError.badArgument(
                name: "attachments",
                reason: "it has \(entries.count) images; at most \(ToolCatalog.maximumAttachments) are accepted")
        }
        var labels = Set<String>()
        return try entries.map { entry in
            try entry.allowOnly(["imageURL", "orientation", "label"])
            let image = try scope.resolveForReading(
                try entry.requiredString("imageURL"), argument: entry.name("imageURL"))
            let label = try entry.nonEmptyString("label")
            if requireLabels, label == nil {
                throw ToolError.badArgument(
                    name: entry.name("label"), reason: "tools need every attachment to have a label")
            }
            if let label, !labels.insert(label).inserted {
                throw ToolError.badArgument(name: entry.name("label"), reason: "two attachments share one label")
            }
            return ImageInput(
                image: image, orientation: try entry.choice("orientation", as: ImageOrientation.self),
                label: label)
        }
    }

    private func parseSampling(_ arguments: Arguments) throws -> SamplingChoice? {
        guard let mode = try arguments.fields.object("samplingMode") else { return nil }
        try mode.allowOnly(["greedy", "random"])
        switch try mode.exactOne() {
        case "greedy":
            guard try mode.bool("greedy") == true else {
                throw ToolError.badArgument(name: mode.name("greedy"), reason: "true was expected")
            }
            return .greedy
        default:
            let random = try mode.requiredObject("random")
            try random.allowOnly(["top", "probabilityThreshold", "seed"])
            let kind = try random.exactlyOne(of: ["top", "probabilityThreshold"])
            var seed: UInt64?
            if let value = try random.int("seed") {
                guard value >= 0 else {
                    throw ToolError.badArgument(name: random.name("seed"), reason: "it is negative")
                }
                seed = UInt64(value)
            }
            if kind == "top" {
                let top = arguments.clamp(
                    try random.int("top") ?? 1, to: ToolCatalog.topRange, name: random.name("top"))
                return .top(top, seed: seed)
            }
            let threshold = arguments.clamp(
                try random.double("probabilityThreshold") ?? 0, to: ToolCatalog.probabilityThresholdRange,
                name: random.name("probabilityThreshold"))
            return .probabilityThreshold(threshold, seed: seed)
        }
    }

    private func render(
        _ result: GenerationResult, arguments: Arguments, settings: GenerationSettings, structured: Bool
    ) -> String {
        var notices = arguments.notices
        if result.reachedTimeLimit {
            notices.append(
                Notice.partial(after: result.text.count, things: "characters", narrowBy: "maximumResponseTokens"))
        } else if let limit = settings.maximumResponseTokens, result.usage.outputTokens >= limit {
            notices.append(
                "The response may have been cut at maximumResponseTokens=\(limit); the framework ends it there without an error. Raise it for a longer response."
            )
        }
        if let path = result.transcriptPath {
            notices.append("Created the transcript file \(URL(fileURLWithPath: path).lastPathComponent) at \(path).")
        }
        if let reason = result.transcriptNotSaved { notices.append("The transcript was not saved. \(reason)") }
        return ToolStandard.fitting(result.text.count) { size in
            let rendered = Format.generation(result, structured: structured, size: size)
            return ToolStandard.withNotices(notices + [rendered.cut].compactMap { $0 }, rendered.text)
        }
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? "(unknown)"
    }
}

extension Fields {
    fileprivate func exactOne() throws -> String {
        try exactlyOne(of: ["greedy", "random"])
    }
}

extension Arguments {
    func clamp(_ value: Int, to range: ClosedRange<Int>, name: String) -> Int {
        var added: [String] = []
        let used = ToolStandard.clamp(value, to: range, argument: name, notices: &added)
        added.forEach(append)
        return used
    }

    func clamp(_ value: Double, to range: ClosedRange<Double>, name: String) -> Double {
        let used = Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
        if used != value {
            append(Notice.adjusted(argument: name, asked: value, range: range, used: used))
        }
        return used
    }
}
