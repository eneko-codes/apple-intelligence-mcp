import Foundation

public enum IntelligenceMCPServer {

    public static let name = "apple-intelligence-mcp"
    public static let version = "2.0.1"

    public static func run(
        store: any IntelligenceStore = SystemIntelligenceStore(),
        resolver: any PathResolver = SystemPathResolver()
    ) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(
                tools: IntelligenceTools(store: store, resolver: resolver), log: CallLog(server: name).append))
    }

    public static func handler(tools: IntelligenceTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version, catalog: ToolCatalog.all(),
            tools: tools, log: log)
    }
}
