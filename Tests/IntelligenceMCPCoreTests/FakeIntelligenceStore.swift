import Foundation
import Synchronization

@testable import IntelligenceMCPCore

final class FakeIntelligenceStore: IntelligenceStore, @unchecked Sendable {

    struct Existing {
        var files: Set<String> = []
        var folders: Set<String> = ["/work", "/work/out", "/other"]
    }

    var existing = Existing()
    var model = ModelStatus(
        isAvailable: true, contextSize: 8192, variantDisplayName: "Fake Core",
        capabilities: ["vision": true, "guidedGeneration": true, "reasoning": false, "toolCalling": true])
    var languages: [LanguageRecord] = (0..<120).map {
        LanguageRecord(
            maximalIdentifier: "xx-Latn-\(String(format: "%03d", $0))", minimalIdentifier: "xx\($0)",
            languageCode: "xx", script: "Latn", region: String(format: "%03d", $0))
    }
    var supportedLocales: Set<String> = ["es-ES"]
    var textResult = GenerationResult(
        text: "Hello.", isComplete: true, reachedTimeLimit: false,
        usage: UsageRecord(inputTokens: 10, cachedInputTokens: 2, outputTokens: 3, reasoningTokens: 0),
        transcriptPath: nil)
    var tokenCounts = TokenCounts(prompt: 7)
    var failure: ToolError?
    var macOSRefused: [String] = []
    var modeRefused: [String] = []
    private let probes = Mutex<[String]>([])
    var probed: [String] { probes.withLock { $0 } }

    private let requests = Mutex<[Any]>([])
    var recorded: [Any] { requests.withLock { $0 } }
    var lastText: TextRequest? { recorded.compactMap { $0 as? TextRequest }.last }
    var lastSchema: SchemaRequest? { recorded.compactMap { $0 as? SchemaRequest }.last }
    var lastTokens: TokenCountRequest? { recorded.compactMap { $0 as? TokenCountRequest }.last }
    var lastFeedback: FeedbackRequest? { recorded.compactMap { $0 as? FeedbackRequest }.last }
    private let budgets = Mutex<[Duration]>([])
    var budgetsSeen: [Duration] { budgets.withLock { $0 } }

    func canonicalise(_ path: String) throws -> CanonicalPath {
        guard path.hasPrefix("/") else {
            throw ToolError.badArgument(name: "path", reason: "it is not absolute")
        }
        let parent = (path as NSString).deletingLastPathComponent
        return CanonicalPath(
            path: path, exists: existing.files.contains(path) || existing.folders.contains(path),
            parentIsDirectory: existing.folders.contains(parent))
    }

    func probe(_ path: String) -> FolderState {
        probes.withLock { $0.append(path) }
        func inside(_ folders: [String]) -> Bool { folders.contains { path == $0 || path.hasPrefix($0 + "/") } }
        if inside(macOSRefused) { return .macOSRefused }
        if inside(modeRefused) { return .modeRefused }
        return existing.files.contains(path) || existing.folders.contains(path) ? .reachable : .missing
    }

    func status() -> ModelStatus { model }

    func supportedLanguages() -> [LanguageRecord] { languages }

    func supportsLocale(identifier: String) -> Bool { supportedLocales.contains(identifier) }

    func respond(_ request: TextRequest, budget: Duration) async throws -> GenerationResult {
        if let failure { throw failure }
        requests.withLock { $0.append(request) }
        budgets.withLock { $0.append(budget) }
        return textResult
    }

    func respond(_ request: SchemaRequest, budget: Duration) async throws -> GenerationResult {
        if let failure { throw failure }
        requests.withLock { $0.append(request) }
        return textResult
    }

    func countTokens(_ request: TokenCountRequest) async throws -> TokenCounts {
        requests.withLock { $0.append(request) }
        return tokenCounts
    }

    func logFeedback(_ request: FeedbackRequest) async throws -> FeedbackReceipt {
        requests.withLock { $0.append(request) }
        return FeedbackReceipt(path: request.destination.path, bytes: 99)
    }
}

struct FakeResolver: PathResolver {
    let store: FakeIntelligenceStore

    func canonicalise(_ path: String) throws -> CanonicalPath { try store.canonicalise(path) }

    func probe(_ path: String) -> FolderState { store.probe(path) }
}

func makeTools(
    _ store: FakeIntelligenceStore = FakeIntelligenceStore(), timeout: Duration = ToolCatalog.callTimeout,
    folders: ChosenFolders = ChosenFolders(paths: [], canWrite: true)
) -> IntelligenceTools {
    IntelligenceTools(store: store, resolver: FakeResolver(store: store), folders: folders, timeout: timeout)
}

func call(_ tools: IntelligenceTools, _ name: String, _ arguments: [String: Value] = [:]) async
    -> ToolOutput
{
    await tools.handle(ToolCall(name: name, arguments: arguments))
}
