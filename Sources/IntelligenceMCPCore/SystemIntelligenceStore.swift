import FoundationModels
import ImageIO
import Synchronization
import Vision

public struct SystemIntelligenceStore: IntelligenceStore {

    public init() {}

    public static let largestImageBytes = 50 * 1024 * 1024
    public static let largestTranscriptBytes = 64 * 1024 * 1024
    public static let cancellationGrace = Duration.seconds(5)
    public static let refusalExplanationBudget = Duration.seconds(20)

    public func status() -> ModelStatus {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return ModelStatus(
                isAvailable: true, contextSize: model.contextSize,
                variantDisplayName: model.variant.displayName,
                capabilities: [
                    "vision": model.capabilities.contains(.vision),
                    "guidedGeneration": model.capabilities.contains(.guidedGeneration),
                    "reasoning": model.capabilities.contains(.reasoning),
                    "toolCalling": model.capabilities.contains(.toolCalling),
                ])
        case .unavailable(let reason):
            return ModelStatus(isAvailable: false, unavailableReason: Self.describe(reason))
        }
    }

    static func describe(_ availability: SystemLanguageModel.Availability) -> String {
        switch availability {
        case .available: return "available"
        case .unavailable(let reason): return describe(reason)
        }
    }

    static func describe(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible: return "deviceNotEligible: this Mac cannot run Apple Intelligence"
        case .appleIntelligenceNotEnabled:
            return "appleIntelligenceNotEnabled: Apple Intelligence is turned off. Turn it on in System Settings → Apple Intelligence & Siri."
        case .modelNotReady: return "modelNotReady: the model is still downloading or the system is not ready"
        @unknown default: return "unavailable for a reason this server does not know"
        }
    }

    public func supportedLanguages() -> [LanguageRecord] {
        SystemLanguageModel.default.supportedLanguages.map { language in
            LanguageRecord(
                maximalIdentifier: language.maximalIdentifier,
                minimalIdentifier: language.minimalIdentifier,
                languageCode: language.languageCode?.identifier,
                script: language.script?.identifier,
                region: language.region?.identifier)
        }.sorted { $0.maximalIdentifier < $1.maximalIdentifier }
    }

    public func supportsLocale(identifier: String) -> Bool {
        SystemLanguageModel.default.supportsLocale(Locale(identifier: identifier))
    }

    public func respond(_ request: TextRequest, budget: Duration) async throws -> GenerationResult {
        do {
            let model = try Self.model(request.settings)
            let prompt = try Self.prompt(request.prompt)
            let session = try Self.session(model: model, conversation: request.conversation)
            let options = Self.options(request.settings)
            return try await Self.run(
                session: session, budget: budget, destination: request.transcriptDestination
            ) { progress in
                let stream = session.streamResponse(to: prompt, options: options)
                for try await snapshot in stream {
                    progress.update(text: snapshot.content, isComplete: false, usage: Self.usage(snapshot.usage))
                }
            }
        } catch {
            throw await Self.translate(error)
        }
    }

    public func respond(_ request: SchemaRequest, budget: Duration) async throws -> GenerationResult {
        do {
            let model = try Self.model(request.settings)
            let schema = try SystemSchemaBuilder.generationSchema(for: request.schema)
            let prompt = try Self.prompt(request.prompt)
            let session = try Self.session(model: model, conversation: request.conversation)
            let options = Self.options(request.settings)
            let contextOptions = ContextOptions(includeSchemaInPrompt: request.includeSchemaInPrompt)
            return try await Self.run(
                session: session, budget: budget, destination: request.transcriptDestination
            ) { progress in
                let stream = session.streamResponse(
                    to: prompt, schema: schema, options: options, contextOptions: contextOptions)
                for try await snapshot in stream {
                    progress.update(
                        text: snapshot.rawContent.jsonString, isComplete: snapshot.rawContent.isComplete,
                        usage: Self.usage(snapshot.usage))
                }
            }
        } catch {
            throw await Self.translate(error)
        }
    }

    public func countTokens(_ request: TokenCountRequest) async throws -> TokenCounts {
        do {
            let model = SystemLanguageModel.default
            guard model.isAvailable else {
                throw ToolError.modelUnavailable(reason: Self.describe(model.availability))
            }
            var counts = TokenCounts()
            if let prompt = request.prompt {
                counts.prompt = try await model.tokenCount(for: try Self.prompt(prompt))
            }
            if let instructions = request.instructions {
                counts.instructions = try await model.tokenCount(for: Instructions(instructions))
            }
            if let schema = request.schema {
                counts.schema = try await model.tokenCount(
                    for: try SystemSchemaBuilder.generationSchema(for: schema))
            }
            if let tools = request.tools {
                counts.tools = try await model.tokenCount(for: Self.tools(tools))
            }
            if let path = request.transcript {
                counts.transcript = try await model.tokenCount(for: try Self.readTranscript(path))
            }
            return counts
        } catch {
            throw await Self.translate(error)
        }
    }

    public func logFeedback(_ request: FeedbackRequest) async throws -> FeedbackReceipt {
        do {
            let transcript = try Self.readTranscript(request.transcript)
            let session = LanguageModelSession(model: SystemLanguageModel.default, tools: [], transcript: transcript)
            let sentiment: LanguageModelFeedback.Sentiment? = request.sentiment.map {
                switch $0 {
                case .positive: .positive
                case .negative: .negative
                case .neutral: .neutral
                }
            }
            let issues = request.issues.map {
                LanguageModelFeedback.Issue(category: Self.category($0.category), explanation: $0.explanation)
            }
            let data: Data
            switch request.desiredResponse {
            case .text(let text)?:
                data = session.logFeedbackAttachment(
                    sentiment: sentiment, issues: issues, desiredResponseText: text)
            case .contentJSON(let json)?:
                let content = try GeneratedContent(json: json)
                data = session.logFeedbackAttachment(
                    sentiment: sentiment, issues: issues, desiredResponseContent: content)
            case nil:
                data = session.logFeedbackAttachment(
                    sentiment: sentiment, issues: issues, desiredOutput: nil)
            }
            try Self.writeNew(data, to: request.destination)
            return FeedbackReceipt(path: request.destination.path, bytes: data.count)
        } catch {
            throw await Self.translate(error)
        }
    }

    private static func category(_ category: FeedbackCategory) -> LanguageModelFeedback.Issue.Category {
        switch category {
        case .unhelpful: .unhelpful
        case .tooVerbose: .tooVerbose
        case .didNotFollowInstructions: .didNotFollowInstructions
        case .incorrect: .incorrect
        case .stereotypeOrBias: .stereotypeOrBias
        case .suggestiveOrSexual: .suggestiveOrSexual
        case .vulgarOrOffensive: .vulgarOrOffensive
        case .triggeredGuardrailUnexpectedly: .triggeredGuardrailUnexpectedly
        }
    }

    private static func model(_ settings: GenerationSettings) throws -> SystemLanguageModel {
        let useCase: SystemLanguageModel.UseCase =
            settings.useCase == .general ? .general : .contentTagging
        let guardrails: SystemLanguageModel.Guardrails =
            settings.guardrails == .default ? .default : .permissiveContentTransformations
        let model = SystemLanguageModel(useCase: useCase, guardrails: guardrails)
        guard model.isAvailable else {
            throw ToolError.modelUnavailable(reason: describe(model.availability))
        }
        return model
    }

    private static func tools(_ tools: [BuiltInTool]) -> [any FoundationModels.Tool] {
        tools.map { tool -> any FoundationModels.Tool in
            switch tool {
            case .ocr: OCRTool()
            case .barcodeReader: BarcodeReaderTool()
            }
        }
    }

    private static func session(model: SystemLanguageModel, conversation: Conversation) throws
        -> LanguageModelSession
    {
        let tools = tools(conversation.tools)
        let session: LanguageModelSession
        if let path = conversation.transcript {
            session = LanguageModelSession(model: model, tools: tools, transcript: try readTranscript(path))
        } else {
            session = LanguageModelSession(model: model, tools: tools, instructions: conversation.instructions)
        }
        session.transcriptErrorHandlingPolicy = .preserveTranscript
        return session
    }

    private static func options(_ settings: GenerationSettings) -> GenerationOptions {
        let sampling: GenerationOptions.SamplingMode? =
            switch settings.sampling {
            case nil: nil
            case .greedy?: .greedy
            case .top(let count, let seed)?: .random(top: count, seed: seed)
            case .probabilityThreshold(let threshold, let seed)?:
                .random(probabilityThreshold: threshold, seed: seed)
            }
        let toolCallingMode: GenerationOptions.ToolCallingMode? =
            switch settings.toolCallingMode {
            case nil: nil
            case .allowed?: .allowed
            case .disallowed?: .disallowed
            }
        return GenerationOptions(
            samplingMode: sampling, temperature: settings.temperature,
            maximumResponseTokens: settings.maximumResponseTokens, toolCallingMode: toolCallingMode)
    }

    private static func prompt(_ input: PromptInput) throws -> Prompt {
        let attachments = try input.images.map { image -> Attachment<ImageAttachmentContent> in
            try validateImage(image.image)
            var attachment = Attachment(
                imageURL: URL(fileURLWithPath: image.image.path),
                orientation: image.orientation.map(orientation))
            if let label = image.label { attachment = attachment.label(label) }
            return attachment
        }
        let text = input.text
        return Prompt {
            text
            attachments
        }
    }

    private static func orientation(_ orientation: ImageOrientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: .up
        case .upMirrored: .upMirrored
        case .down: .down
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .right: .right
        case .rightMirrored: .rightMirrored
        case .left: .left
        }
    }

    static func validateImage(_ path: ScopedPath) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: path.path)[.size] as? Int) ?? nil
        guard (size ?? 0) <= largestImageBytes else {
            throw ToolError.badArgument(
                name: "imageURL",
                reason: "'\(ToolStandard.echo(path.path))' is \(size ?? 0) bytes; at most \(largestImageBytes) are accepted")
        }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path.path) as CFURL, nil),
            CGImageSourceGetCount(source) > 0
        else {
            do {
                _ = try FileHandle(forReadingFrom: URL(fileURLWithPath: path.path)).close()
            } catch {
                if let refusal = SystemPathResolver.refusal(of: error, path: path.path, writing: false) { throw refusal }
            }
            throw ToolError.unreadableImage(path: path.path)
        }
    }

    private static func readFile(_ path: ScopedPath, largest: Int, kind: String) throws -> Data {
        let url = URL(fileURLWithPath: path.path)
        do {
            let size = (try FileManager.default.attributesOfItem(atPath: path.path)[.size] as? Int) ?? 0
            guard size <= largest else {
                throw ToolError.badArgument(
                    name: kind,
                    reason: "'\(ToolStandard.echo(path.path))' is \(size) bytes; at most \(largest) are accepted")
            }
            return try Data(contentsOf: url)
        } catch let error as ToolError {
            throw error
        } catch {
            if let refusal = SystemPathResolver.refusal(of: error, path: path.path, writing: false) { throw refusal }
            throw ToolError.storeFailure(error.localizedDescription)
        }
    }

    static func readTranscript(_ path: ScopedPath) throws -> Transcript {
        let data = try readFile(path, largest: largestTranscriptBytes, kind: "transcript")
        do {
            return try JSONDecoder().decode(Transcript.self, from: data)
        } catch {
            throw ToolError.unreadableTranscript(path: path.path, reason: "it is not a transcript JSON file")
        }
    }

    static func writeNew(_ data: Data, to destination: ScopedPath) throws {
        let descriptor = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else {
            let code = errno
            if code == EEXIST { throw ToolError.destinationExists(path: destination.path) }
            if code == EPERM { throw ToolError.macOSRefused(path: destination.path, writing: true) }
            if code == EACCES { throw ToolError.filePermissionRefused(path: destination.path, writing: true) }
            throw ToolError.saveFailed(path: destination.path, reason: String(cString: strerror(code)))
        }
        var failure: Int32?
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = errno
                    return
                }
                offset += written
            }
        }
        if close(descriptor) != 0, failure == nil { failure = errno }
        if let failure {
            unlink(destination.path)
            throw ToolError.saveFailed(path: destination.path, reason: String(cString: strerror(failure)))
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? nil
        guard size == data.count else {
            unlink(destination.path)
            throw ToolError.saveFailed(path: destination.path, reason: "the file on disk does not hold what was written")
        }
    }

    private static func usage(_ usage: LanguageModelSession.Usage) -> UsageRecord {
        UsageRecord(
            inputTokens: usage.input.totalTokenCount, cachedInputTokens: usage.input.cachedTokenCount,
            outputTokens: usage.output.totalTokenCount, reasoningTokens: usage.output.reasoningTokenCount)
    }

    private final class Progress: Sendable {
        struct Snapshot: Sendable {
            var text = ""
            var isComplete = false
            var usage = UsageRecord()
        }

        private let state = Mutex(Snapshot())

        func update(text: String, isComplete: Bool, usage: UsageRecord) {
            state.withLock { $0 = Snapshot(text: text, isComplete: isComplete, usage: usage) }
        }

        func finish() {
            state.withLock { $0.isComplete = true }
        }

        var current: Snapshot { state.withLock { $0 } }
    }

    private static func run(
        session: LanguageModelSession, budget: Duration, destination: ScopedPath?,
        consume: @escaping @Sendable (Progress) async throws -> Void
    ) async throws -> GenerationResult {
        let progress = Progress()
        let task = Task { try await consume(progress) }
        let outcome = await Deadline.run(within: budget) { await task.result }
        var reachedTimeLimit = false
        switch outcome {
        case .success?:
            progress.finish()
        case .failure(let error)?:
            throw error
        case nil:
            task.cancel()
            _ = await Deadline.run(within: cancellationGrace) { await task.result }
            reachedTimeLimit = true
        }
        let snapshot = progress.current
        if reachedTimeLimit && snapshot.text.isEmpty {
            throw ToolError.timedOut(seconds: Int(budget.components.seconds))
        }

        var savedPath: String?
        var notSaved: String?
        if let destination {
            do {
                try writeNew(try JSONEncoder().encode(session.transcript), to: destination)
                savedPath = destination.path
            } catch let error as ToolError {
                notSaved = error.message
            } catch {
                notSaved = ToolError.saveFailed(path: destination.path, reason: error.localizedDescription).message
            }
        }
        return GenerationResult(
            text: snapshot.text, isComplete: snapshot.isComplete && !reachedTimeLimit,
            reachedTimeLimit: reachedTimeLimit, usage: snapshot.usage, transcriptPath: savedPath,
            transcriptNotSaved: notSaved)
    }

    static func translate(_ error: any Error) async -> ToolError {
        if let error = error as? ToolError { return error }
        if let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded(let context):
                return .generationFailed(
                    """
                    The request needs \(context.tokenCount) tokens and the context window holds \(context.contextSize), counting the prompt, the instructions, the schema, the tools, the images and the response together.

                    Shorten the prompt, drop attachments, resume a shorter transcript or lower maximumResponseTokens. intelligence_count_tokens measures each part.
                    """)
            case .rateLimited(let limited):
                let reset = limited.resetDate.map { " It resets at \($0.formatted(.iso8601))." } ?? ""
                return .generationFailed("The model is rate limited.\(reset)")
            case .guardrailViolation:
                return .generationFailed(
                    """
                    Apple's guardrails blocked the prompt or the response.

                    guardrails=permissiveContentTransformations relaxes them for text output of intelligence_respond; it has no effect with a schema.
                    """)
            case .refusal(let refusal):
                let explanation = await refusalExplanation(refusal)
                return .generationFailed(
                    "The model refused the request: \(ToolStandard.echo(explanation))")
            case .unsupportedCapability(let capability):
                return .generationFailed(
                    "The on-device model does not support what the request needs: \(ToolStandard.echo(capability.debugDescription))"
                )
            case .unsupportedTranscriptContent(let content):
                return .generationFailed(
                    "The transcript holds content the model cannot take: \(ToolStandard.echo(content.debugDescription))"
                )
            case .unsupportedGenerationGuide(let guide):
                return .generationFailed(
                    """
                    The model cannot apply one of the schema's guides\(guide.schemaName.map { " (schema '\(ToolStandard.echo($0))')" } ?? "").

                    A pattern guide accepts only part of regular expression syntax: \\d, \\w, groups and alternation work, bracket classes such as [A-Z] do not. Remove the guide or use anyOf. Check that every minimum is not above its maximum.
                    """)
            case .unsupportedLanguageOrLocale(let language):
                return .generationFailed(
                    "The model does not support the language '\(ToolStandard.echo(language.languageCode.identifier))'. intelligence_list_languages lists the supported ones."
                )
            case .timeout:
                return .generationFailed("The model reported a timeout. Ask for less and try again.")
            @unknown default:
                return .storeFailure(error.localizedDescription)
            }
        }
        if let error = error as? SystemLanguageModel.Error {
            switch error {
            case .assetsUnavailable:
                return .modelUnavailable(reason: "the model's assets are not available yet")
            @unknown default:
                return .storeFailure(error.localizedDescription)
            }
        }
        if let error = error as? LanguageModelSession.ToolCallError {
            return .generationFailed(
                "The built-in tool '\(ToolStandard.echo(error.tool.name))' failed: \(ToolStandard.echo(error.underlyingError.localizedDescription))"
            )
        }
        if let error = error as? GenerationSchema.SchemaError {
            return .badArgument(
                name: "root", reason: "the schema is not valid: \(ToolStandard.echo(error.localizedDescription))")
        }
        if let error = error as? GeneratedContent.ParsingError {
            return .badArgument(
                name: "desiredResponseContent",
                reason: "it is not valid JSON: \(ToolStandard.echo(error.debugDescription))")
        }
        return .storeFailure(error.localizedDescription)
    }

    private static func refusalExplanation(_ refusal: LanguageModelError.Refusal) async -> String {
        let explained = await Deadline.run(within: refusalExplanationBudget) {
            try? await refusal.explanation.content
        }
        if let explained, let text = explained { return text }
        return refusal.debugDescription
    }
}
