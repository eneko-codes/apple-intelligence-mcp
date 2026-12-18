import Foundation

public struct CanonicalPath: Sendable, Equatable {
    public let path: String
    public let exists: Bool
    public let parentIsDirectory: Bool

    public init(path: String, exists: Bool = false, parentIsDirectory: Bool = true) {
        self.path = path
        self.exists = exists
        self.parentIsDirectory = parentIsDirectory
    }
}

public enum FolderState: String, Sendable, Equatable {
    case reachable
    case missing
    case macOSRefused
    case modeRefused
}

public protocol PathResolver: Sendable {
    func canonicalise(_ path: String) throws -> CanonicalPath
    func probe(_ path: String) -> FolderState
}

public struct SystemPathResolver: PathResolver {

    public init() {}

    private var fileManager: FileManager { .default }

    public func canonicalise(_ path: String) throws -> CanonicalPath {
        let expanded = UserHome.expandingTilde(in: path)
        guard expanded.hasPrefix("/") else {
            throw ToolError.badArgument(
                name: "path",
                reason: "'\(ToolStandard.echo(path))' is not absolute. Give a full path, or one starting with ~")
        }
        let standardised = URL(fileURLWithPath: expanded).standardizedFileURL
        let resolved: String
        if exists(standardised.path) {
            resolved = standardised.resolvingSymlinksInPath().path
        } else {
            var missing: [String] = []
            var ancestor = standardised
            var rebuilt = standardised.path
            while ancestor.path != "/" {
                missing.append(ancestor.lastPathComponent)
                ancestor = ancestor.deletingLastPathComponent()
                if exists(ancestor.path) {
                    rebuilt = missing.reversed().reduce(ancestor.resolvingSymlinksInPath()) {
                        $0.appendingPathComponent($1)
                    }.path
                    break
                }
            }
            resolved = rebuilt
        }
        var isDirectory: ObjCBool = false
        let parent = (resolved as NSString).deletingLastPathComponent
        let parentIsDirectory = fileManager.fileExists(atPath: parent, isDirectory: &isDirectory) && isDirectory.boolValue
        return CanonicalPath(path: resolved, exists: exists(resolved), parentIsDirectory: parentIsDirectory)
    }

    private func exists(_ path: String) -> Bool {
        var status = stat()
        return lstat(path, &status) == 0
    }

    public func probe(_ path: String) -> FolderState {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: return .missing
            case EACCES: return .modeRefused
            default: return .macOSRefused
            }
        }
        close(descriptor)
        return .reachable
    }

    static func errnoCode(of error: Error) -> Int32? {
        let bridged = error as NSError
        if bridged.domain == NSPOSIXErrorDomain { return Int32(bridged.code) }
        if let underlying = bridged.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return Int32(underlying.code)
        }
        return nil
    }

    static func refusal(of error: Error, path: String, writing: Bool) -> ToolError? {
        switch errnoCode(of: error) {
        case EPERM?: return .macOSRefused(path: path, writing: writing)
        case EACCES?: return .filePermissionRefused(path: path, writing: writing)
        default:
            let bridged = error as NSError
            guard bridged.domain == NSCocoaErrorDomain,
                bridged.code == NSFileReadNoPermissionError || bridged.code == NSFileWriteNoPermissionError
            else { return nil }
            return .macOSRefused(path: path, writing: writing)
        }
    }
}
