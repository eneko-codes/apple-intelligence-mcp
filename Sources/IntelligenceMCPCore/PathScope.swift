import Foundation

public struct ScopedPath: Sendable, Equatable, Hashable {
    public let path: String

    fileprivate init(path: String) {
        self.path = path
    }
}

public struct PathScope: Sendable {
    private let resolver: any PathResolver

    public init(resolver: any PathResolver) {
        self.resolver = resolver
    }

    private static func normalise(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }

    private func canonical(_ raw: String, argument: String) throws -> CanonicalPath {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ToolError.badArgument(name: argument, reason: "it is empty")
        }
        do {
            let found = try resolver.canonicalise(trimmed)
            return CanonicalPath(
                path: Self.normalise(found.path), exists: found.exists, parentIsDirectory: found.parentIsDirectory)
        } catch ToolError.badArgument(_, let reason) {
            throw ToolError.badArgument(name: argument, reason: reason)
        }
    }

    public func resolveForReading(_ raw: String, argument: String) throws -> ScopedPath {
        let found = try canonical(raw, argument: argument)
        switch resolver.probe(found.path) {
        case .reachable: return ScopedPath(path: found.path)
        case .missing: throw ToolError.notFound(path: found.path)
        case .macOSRefused: throw ToolError.macOSRefused(path: found.path, writing: false)
        case .modeRefused: throw ToolError.filePermissionRefused(path: found.path, writing: false)
        }
    }

    public func resolveNewFile(_ raw: String, argument: String) throws -> ScopedPath {
        let found = try canonical(raw, argument: argument)
        guard !found.exists else { throw ToolError.destinationExists(path: found.path) }
        guard found.parentIsDirectory else { throw ToolError.destinationFolderMissing(path: found.path) }
        return ScopedPath(path: found.path)
    }
}
