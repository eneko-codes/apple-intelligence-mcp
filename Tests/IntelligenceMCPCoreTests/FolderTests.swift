import Foundation
import Testing

@testable import IntelligenceMCPCore

@Suite("What the repository's files grant and say, and how a call names what it touched")
struct FolderTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func property(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: path))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The entitlements hold the sandbox, Downloads read and write, three read-only folders and the log folder")
    func entitlements() throws {
        let entitlements = try property("Resources/entitlements.plist")
        #expect(
            Set(entitlements.keys) == [
                "com.apple.security.app-sandbox",
                "com.apple.security.files.downloads.read-write",
                "com.apple.security.temporary-exception.files.home-relative-path.read-only",
                "com.apple.security.temporary-exception.files.home-relative-path.read-write",
            ])
        #expect(entitlements["com.apple.security.files.downloads.read-write"] as? Bool == true)
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-only"] as? [String]
                == ["/Desktop/", "/Documents/", "/Code/"])
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("The entitlement folders are the ones the status tool names")
    func entitlementsMatchStatus() throws {
        let entitlements = try property("Resources/entitlements.plist")
        let readOnly = try #require(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-only"] as? [String])
        let named = Folders.reachable(home: "").filter { !$0.canCreateFiles }.map { $0.path + "/" }
        #expect(readOnly == named)
        #expect(Folders.reachable(home: "").filter(\.canCreateFiles).map(\.name) == ["Downloads"])
    }

    @Test("Info.plist asks for Desktop, Documents and Downloads and for no volume")
    func usageDescriptions() throws {
        let info = try property("Resources/Info.plist")
        let keys = info.keys.filter { $0.hasSuffix("UsageDescription") }
        #expect(
            Set(keys) == ["NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription", "NSDownloadsFolderUsageDescription"])
        #expect((info["NSDesktopFolderUsageDescription"] as? String)?.contains("create") == false)
        #expect((info["NSDownloadsFolderUsageDescription"] as? String)?.contains("create") == true)
    }

    @Test("The manifest has no folder setting and passes the program no arguments")
    func manifestHasNoFolderSettings() throws {
        let data = try Data(contentsOf: Self.root.appending(path: "extension/manifest.json"))
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["user_config"] == nil)
        let server = try #require(manifest["server"] as? [String: Any])
        let configuration = try #require(server["mcp_config"] as? [String: Any])
        #expect(configuration["args"] == nil)
    }

    @Test("Nothing in the code, scripts or texts names a folder list or a root")
    func noRoots() throws {
        let enumerator = FileManager.default.enumerator(at: Self.root.appending(path: "Sources"), includingPropertiesForKeys: nil)
        let code = (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
        let texts = ["README.md", "CLAUDE.md", "extension/manifest.json", "scripts/pack.sh"].map { Self.root.appending(path: $0) }
        for file in code + texts {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["read_roots", "write_roots", "readRoots", "writeRoots", "--read-roots", "Folders Claude may"] {
                #expect(!text.contains(word), "\(file.lastPathComponent): \(word)")
            }
        }
    }

    @Test("A call names the request kind and the files in its path arguments, and never the prompt")
    func objectsOfACall() {
        let arguments: [String: Value] = [
            "prompt": "Summarise the invented contract of ACME Ltd.", "instructions": "Be brief.",
            "attachments": [["imageURL": "/Users/user/Documents/invoice.png", "label": "invoice"], ["imageURL": "~/Desktop/receipt.png"]],
            "transcript": "/Users/user/Downloads/earlier.json", "transcriptDestination": "~/Downloads/later.json",
        ]
        let objects = IntelligenceTools.objects(of: ToolCall(name: "intelligence_respond", arguments: arguments))
        #expect(objects.map(\.name) == ["Text request", "invoice.png", "receipt.png", "earlier.json", "later.json"])
        #expect(objects.contains(TouchedObject(name: "receipt.png", identifier: UserHome.path + "/Desktop/receipt.png")))
        let everything = objects.map { "\($0.name) \($0.identifier ?? "")" }.joined()
        for word in ["ACME", "contract", "Be brief", "invoice\""] { #expect(!everything.contains(word)) }
    }

    @Test("A result and a failure both name the request, and the log line holds no prompt and no answer")
    func logHoldsNoPrompt() async throws {
        let lines = LockedLines()
        let fake = FakeIntelligenceStore()
        fake.textResult = GenerationResult(
            text: "The answer about Zorblax.", isComplete: true, reachedTimeLimit: false, usage: UsageRecord(),
            transcriptPath: nil)
        let handler = IntelligenceMCPServer.handler(tools: makeTools(fake), log: { lines.add($0) })
        let request = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"intelligence_respond","arguments":{"prompt":"Tell me about Zorblax secrets"}}}"#
        let reply = try #require(await handler.respond(to: request))
        #expect(reply.contains("Zorblax"))
        let logged = lines.all.joined(separator: "\n")
        #expect(logged.contains("Text request"))
        #expect(logged.contains("\"effect\":\"create\""))
        #expect(!logged.contains("Zorblax"))
        let failed = await call(makeTools(fake), "intelligence_respond", ["prompt": ""])
        #expect(failed.isError)
        #expect(failed.objects.map(\.name) == ["Text request"])
    }

    @Test("Languages are named as a person knows them, beside their identifier")
    func languagesNamed() async {
        let fake = FakeIntelligenceStore()
        fake.languages = [
            LanguageRecord(maximalIdentifier: "es-Latn-ES", minimalIdentifier: "es", languageCode: "es", script: "Latn", region: "ES")
        ]
        let output = await call(makeTools(fake), "intelligence_list_languages")
        #expect(output.objects == [TouchedObject(name: "Spanish (Spain)", identifier: "es-Latn-ES")])
        #expect(output.count == 1)
        #expect(output.text.contains("\"name\":\"Spanish (Spain)\""))
    }

    @Test("The Apple Intelligence off reason says where to turn it on")
    func appleIntelligenceOff() {
        let reason = SystemIntelligenceStore.describe(.appleIntelligenceNotEnabled)
        #expect(reason.contains("System Settings → Apple Intelligence & Siri"))
    }
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ line: String) { lock.withLock { lines.append(line) } }

    var all: [String] { lock.withLock { lines } }
}
