import Foundation
import Testing

@testable import IntelligenceMCPCore

@Suite("Finder aliases through a tool call")
struct AliasDispatchTests {

    private let folder: URL
    private let original: URL
    private let alias: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "intelligence-alias-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        original = folder.appending(path: "original.json")
        alias = folder.appending(path: "shortcut.json")
        try Data("{}".utf8).write(to: original)
        try URL.writeBookmarkData(try original.bookmarkData(options: .suitableForBookmarkFile), to: alias)
    }

    private func count(_ store: FakeIntelligenceStore, transcript: URL) async -> ToolOutput {
        await call(
            IntelligenceTools(store: store), ToolCatalog.countTokensName, ["transcript": .string(transcript.path)])
    }

    @Test("An alias is read as its original, and the result says so")
    func followed() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FakeIntelligenceStore()
        let output = await count(store, transcript: alias)
        #expect(!output.isError)
        #expect(output.text.contains("is a Finder alias of"))
        #expect(store.lastTokens?.transcript?.path == original.resolvingSymlinksInPath().path)
    }

    @Test("An alias whose original is gone fails with the reason, and nothing runs")
    func originalGone() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.removeItem(at: original)
        let store = FakeIntelligenceStore()
        let output = await count(store, transcript: alias)
        #expect(output.isError)
        #expect(output.text.contains("is a Finder alias whose original cannot be found"))
        #expect(store.recorded.isEmpty)
    }

    @Test("An alias at the name of a new file is never written through")
    func newFileOnAnAlias() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: ToolError.destinationExists(path: alias.resolvingSymlinksInPath().path)) {
            try PathScope(resolver: SystemPathResolver()).resolveNewFile(alias.path, argument: "feedbackDestination")
        }
    }
}
