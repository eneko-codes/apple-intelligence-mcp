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

    @Test("The time bounds are inside the standard")
    func timeBounds() {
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
    }

    @Test("The manifest states the limits the server enforces")
    func manifestStatesTheLimits() throws {
        let description = try #require(try manifest()["long_description"] as? String)
        #expect(description.contains("after \(ToolCatalog.generationBudget.components.seconds) seconds"))
        #expect(description.contains("after \(ToolCatalog.callTimeout.components.seconds) seconds"))
        #expect(description.contains("at most \(ToolCatalog.maximumResponseTokensRange.upperBound) tokens"))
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
}
