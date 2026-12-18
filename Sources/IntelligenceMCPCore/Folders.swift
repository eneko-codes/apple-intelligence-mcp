import Foundation

public struct ReachableFolder: Sendable, Equatable {
    public let name: String
    public let path: String
    public let canCreateFiles: Bool
    public let isProtectedByPrivacy: Bool

    public var access: String { canCreateFiles ? "read and create new files" : "read only" }
}

public enum Folders {
    public static func reachable(home: String = UserHome.path) -> [ReachableFolder] {
        [
            ReachableFolder(name: "Desktop", path: home + "/Desktop", canCreateFiles: false, isProtectedByPrivacy: true),
            ReachableFolder(name: "Documents", path: home + "/Documents", canCreateFiles: false, isProtectedByPrivacy: true),
            ReachableFolder(name: "Code", path: home + "/Code", canCreateFiles: false, isProtectedByPrivacy: false),
            ReachableFolder(name: "Downloads", path: home + "/Downloads", canCreateFiles: true, isProtectedByPrivacy: true),
        ]
    }

    static func containing(_ path: String, in folders: [ReachableFolder]) -> ReachableFolder? {
        folders.first { path == $0.path || path.hasPrefix($0.path + "/") }
    }

    static func shortName(_ folder: ReachableFolder) -> String { "~/" + folder.name }

    static func summary(_ folders: [ReachableFolder]) -> String {
        let readable = folders.map(shortName)
        let readableList = readable.dropLast().joined(separator: ", ") + " and " + (readable.last ?? "")
        let creatable = folders.filter(\.canCreateFiles).map(shortName).joined(separator: " and ")
        return "read \(readableList), and create new files only in \(creatable)"
    }
}
