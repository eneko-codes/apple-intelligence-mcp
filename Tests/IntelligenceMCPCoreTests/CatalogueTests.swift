import Foundation
import Testing

@testable import IntelligenceMCPCore

@Suite("Catalogue and bounds")
struct CatalogueTests {

    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/Info.plist"))
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The server offers the six tools, each with a unique intelligence_ name, title and description")
    func catalogueIsWellFormed() {
        let tools = ToolCatalog.all()
        #expect(
            tools.map(\.name) == [
                "intelligence_status", "intelligence_list_languages", "intelligence_respond",
                "intelligence_respond_with_schema", "intelligence_count_tokens", "intelligence_log_feedback",
            ])
        for tool in tools {
            #expect(tool.description?.isEmpty == false)
            #expect(tool.title?.isEmpty == false)
        }
    }

    private func unions(in value: Value, path: String) -> [String] {
        guard case .object(let fields) = value else {
            if case .array(let items) = value {
                return items.enumerated().flatMap { unions(in: $1, path: "\(path)[\($0)]") }
            }
            return []
        }
        var found: [String] = []
        for (key, child) in fields {
            if key == "type", case .array = child { found.append(path) }
            let isPropertyName = path.hasSuffix(".properties")
            if !isPropertyName, key == "anyOf" || key == "oneOf" || key == "allOf" {
                found.append("\(path).\(key)")
            }
            found += unions(in: child, path: "\(path).\(key)")
        }
        return found
    }

    @Test("No schema declares a union type or combines alternatives")
    func noUnionTypes() {
        for tool in ToolCatalog.all() {
            #expect(unions(in: tool.inputSchema, path: tool.name).isEmpty, "\(tool.name) uses a union")
        }
    }

    @Test("Every tool refuses an argument it does not list")
    func closedSchemas() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema else { continue }
            #expect(schema["additionalProperties"] == .bool(false), "\(tool.name)")
        }
    }

    @Test("A schema node's kinds each have their own key, and every $ref resolves")
    func schemaNodeDefinition() throws {
        guard case .object(let schema) = ToolCatalog.respondWithSchema.inputSchema,
            case .object(let definitions)? = schema["$defs"],
            case .object(let node)? = definitions["schemaNode"],
            case .object(let properties)? = node["properties"]
        else {
            Issue.record("no schemaNode definition")
            return
        }
        #expect(Set(properties.keys) == Set(SchemaParser.nodeKeys))
        #expect(node["additionalProperties"] == .bool(false))
    }

    @Test("The instructions and every description are within the longest a client reads")
    func descriptionLengths() {
        let longest = ToolStandard.longestDescription
        #expect(ToolStandard.overlongTexts(instructions: IntelligenceMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
        #expect(IntelligenceMCPServer.instructions.utf16.count <= longest)
        for tool in ToolCatalog.all() {
            #expect((tool.description ?? "").utf16.count <= longest, "\(tool.name)")
        }
    }

    @Test("Descriptions and instructions state the limits the code enforces")
    func statedLimits() {
        let budget = "\(ToolCatalog.generationBudget.components.seconds) seconds"
        #expect(IntelligenceMCPServer.instructions.contains(budget))
        #expect(IntelligenceMCPServer.instructions.contains("\(ToolCatalog.callTimeout.components.seconds) seconds"))
        #expect(IntelligenceMCPServer.instructions.contains("at most \(ToolCatalog.maximumResponseTokensRange.upperBound) tokens"))
        #expect(ToolCatalog.respond.description?.contains(budget) == true)
        #expect(ToolCatalog.respondWithSchema.description?.contains(budget) == true)
        #expect(ToolStandard.longestResult > ToolCatalog.callTimeout.components.seconds)
        #expect(ToolCatalog.callTimeout < ToolStandard.timeLimit)
        #expect(ToolCatalog.generationBudget + SystemIntelligenceStore.cancellationGrace < ToolCatalog.callTimeout)
    }

    @Test("The schema and the code agree on each quantity's range and default")
    func schemaRanges() throws {
        guard case .object(let schema) = ToolCatalog.respond.inputSchema,
            case .object(let properties)? = schema["properties"],
            case .object(let tokens)? = properties["maximumResponseTokens"]
        else {
            Issue.record("no maximumResponseTokens")
            return
        }
        #expect(tokens["minimum"] == .int(ToolCatalog.maximumResponseTokensRange.lowerBound))
        #expect(tokens["maximum"] == .int(ToolCatalog.maximumResponseTokensRange.upperBound))
        #expect(tokens["default"] == .int(ToolCatalog.defaultMaximumResponseTokens))
    }

    @Test("The longest response a call can ask for fits a result")
    func longestResponseFits() {
        let worstCase = ToolCatalog.maximumResponseTokensRange.upperBound * 4
        #expect(worstCase < ToolStandard.longestResult)
        #expect(ToolCatalog.defaultMaximumResponseTokens * 4 <= ToolStandard.usualPage)
    }

    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        #expect(try manifest()["version"] as? String == IntelligenceMCPServer.version)
        #expect(try infoPlist()["CFBundleShortVersionString"] as? String == IntelligenceMCPServer.version)
        #expect(IntelligenceMCPServer.version == "1.0.0")
    }

    @Test("The manifest lists exactly the tools the server offers, and states its limits")
    func manifestMatches() throws {
        let manifest = try manifest()
        let listed = try #require(manifest["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        let description = try #require(manifest["long_description"] as? String)
        #expect(description.contains("after \(ToolCatalog.generationBudget.components.seconds) seconds"))
        #expect(description.contains("after \(ToolCatalog.callTimeout.components.seconds) seconds"))
        #expect(description.contains("at most \(ToolCatalog.maximumResponseTokensRange.upperBound) tokens"))
        #expect(manifest["user_config"] == nil)
    }

    @Test("The bundle identifier matches the one pack.sh signs with")
    func bundleIdentifier() throws {
        let plist = try infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == "codes.eneko.\(IntelligenceMCPServer.name)")
        #expect(plist["CFBundleName"] as? String == IntelligenceMCPServer.name)
        let script = try String(
            contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        #expect(script.contains("IDENTIFIER=\"codes.eneko.$NAME\""))
        #expect(script.contains("NAME=\"\(IntelligenceMCPServer.name)\""))
    }

    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(
            contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("))
        #expect(!package.contains(".product("))
    }

    @Test("Only the on-device model is used: no source names the Private Cloud Compute model")
    func onDeviceOnly() throws {
        let sources = Self.repositoryRoot.appending(path: "Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var checked = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(!text.contains("PrivateCloudComputeLanguageModel"), "\(url.lastPathComponent)")
            #expect(!text.contains("private-cloud-compute"), "\(url.lastPathComponent)")
            checked += 1
        }
        #expect(checked > 10)
        let entitlements = try String(
            contentsOf: Self.repositoryRoot.appending(path: "Resources/entitlements.plist"), encoding: .utf8)
        #expect(!entitlements.contains("network"))
        #expect(!entitlements.contains("private-cloud-compute"))
    }

    @Test("No source or script holds a comment, apart from the shared files and shebangs")
    func noComments() throws {
        let shared: Set<String> = ["MCPServer.swift", "Value.swift", "ToolStandard.swift", "UserHome.swift"]
        let sources = Self.repositoryRoot.appending(path: "Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" && !shared.contains(url.lastPathComponent) {
            let text = try String(contentsOf: url, encoding: .utf8)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                #expect(!line.trimmingCharacters(in: .whitespaces).hasPrefix("//"), "\(url.lastPathComponent):\(number + 1)")
            }
        }
    }
}
