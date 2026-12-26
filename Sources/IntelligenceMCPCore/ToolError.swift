import Foundation

public enum ToolError: Error, Equatable {
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case notFound(path: String)
    case unreadableImage(path: String)
    case unreadableTranscript(path: String, reason: String)
    case destinationExists(path: String)
    case destinationFolderMissing(path: String)
    case modelUnavailable(reason: String)
    case generationFailed(String)
    case saveFailed(path: String, reason: String)
    case macOSRefused(path: String, writing: Bool)
    case filePermissionRefused(path: String, writing: Bool)
    case storeFailure(String)
    case unknownTool(String)
    case timedOut(seconds: Int)
    case aliasNotFollowed(FinderAlias.Problem)

    public var message: String {
        switch self {
        case .aliasNotFollowed(let problem):
            return problem.localizedDescription

        case .missingArgument(let name):
            return "Missing required argument '\(ToolStandard.echo(name))'."

        case .badArgument(let name, let reason):
            return "Argument '\(ToolStandard.echo(name))' is not valid: \(reason)"

        case .notFound(let path):
            return "Nothing exists at '\(ToolStandard.echo(path))'."

        case .unreadableImage(let path):
            return """
                '\(ToolStandard.echo(path))' could not be decoded as an image.

                This server passes the file to the model as an image attachment: PNG, JPEG, HEIC, TIFF, GIF and BMP are read by ImageIO.
                """

        case .unreadableTranscript(let path, let reason):
            return """
                '\(ToolStandard.echo(path))' is not a transcript this server can use: \(ToolStandard.echo(reason))

                A transcript is the JSON file an earlier intelligence_respond or intelligence_respond_with_schema call wrote with transcriptDestination.
                """

        case .destinationExists(let path):
            return """
                '\(ToolStandard.echo(path))' already exists. This server never overwrites a file: give a path that does not exist yet.
                """

        case .destinationFolderMissing(let path):
            return """
                The folder that would hold '\(ToolStandard.echo(path))' does not exist. This server creates no folders: give a path inside an existing folder.
                """

        case .modelUnavailable(let reason):
            return """
                The on-device model cannot answer: \(reason)

                intelligence_status reports the same reason. This server uses only the on-device model and never Private Cloud Compute, so there is no other model to fall back on.
                """

        case .generationFailed(let detail):
            return detail

        case .saveFailed(let path, let reason):
            return "Saving '\(ToolStandard.echo(path))' failed: \(ToolStandard.echo(reason))"

        case .macOSRefused(let path, let writing):
            return Self.macOSRefusal(path: path, writing: writing)

        case .filePermissionRefused(let path, let writing):
            return Self.filePermissionRefusal(path: path, writing: writing)

        case .storeFailure(let detail):
            return "The call failed: \(ToolStandard.echo(detail))"

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .timedOut(let seconds):
            return """
                The call did not finish within \(seconds) seconds and was abandoned. Nothing was written unless transcriptDestination or feedbackDestination was given; look for that file before repeating the call.

                Ask for less: a smaller maximumResponseTokens, a shorter prompt or fewer attachments.
                """
        }
    }
}

extension ToolError {
    static func macOSRefusal(path: String, writing: Bool, home: String = UserHome.path) -> String {
        let folders = Folders.reachable(home: home)
        let reach = "The App Sandbox, which macOS enforces, decides what this server can reach: it can \(Folders.summary(folders))."
        guard let folder = Folders.containing(path, in: folders) else {
            let advice = writing ? "Give a path inside ~/Downloads." : "Copy the file into one of those folders and pass its new path."
            return "macOS refused access to '\(ToolStandard.echo(path))': it is outside the folders this server can reach. \(reach) \(advice)"
        }
        if writing && !folder.canCreateFiles {
            return """
                macOS refused access to '\(ToolStandard.echo(path))': it is inside \(Folders.shortName(folder)), which this server \
                can only read. \(reach) Give a path inside ~/Downloads.
                """
        }
        guard folder.isProtectedByPrivacy else {
            return """
                macOS refused access to '\(ToolStandard.echo(path))' although it is inside \(Folders.shortName(folder)), which the \
                sandbox allows. The file or its folder may carry a system flag such as Locked in Finder's Get Info, or an access \
                control entry that denies this server.
                """
        }
        return """
            macOS refused access to '\(ToolStandard.echo(path))' although it is inside \(Folders.shortName(folder)), which the \
            sandbox allows. That is macOS's privacy permission, not the file's own permissions: open System Settings → Privacy & \
            Security → Files & Folders → apple-intelligence-mcp and turn on \(folder.name). It takes effect at once.
            """
    }

    static func filePermissionRefusal(path: String, writing: Bool) -> String {
        let doing = writing ? "create a file in its folder" : "read it"
        return """
            The file's own permissions do not let this account \(doing): '\(ToolStandard.echo(path))'. macOS reported an ordinary \
            permission error, not a sandbox or privacy refusal, so System Settings is not the fix. Change the permissions of \
            the \(writing ? "folder" : "file"), for example in Finder's Get Info → Sharing & Permissions.
            """
    }
}
