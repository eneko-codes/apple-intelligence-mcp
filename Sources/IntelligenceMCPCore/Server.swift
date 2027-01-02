import Foundation

public enum IntelligenceMCPServer {

    public static let name = "apple-intelligence-mcp"
    public static let version = "4.0.0"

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
            tools: FolderChoosing(tools, server: name), log: log)
    }
}
