import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import IntelligenceMCPCore

@Suite("Files")
struct FileTests {

    private func scratch() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "intelligence-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func scope() -> PathScope { PathScope(resolver: SystemPathResolver()) }

    @Test("A new file is written once, byte for byte, and never overwritten")
    func writesNewFileOnly() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = try scope().resolveNewFile(folder.appending(path: "t.json").path, argument: "transcriptDestination")
        let data = Data("{\"a\":1}".utf8)
        try SystemIntelligenceStore.writeNew(data, to: destination)
        #expect(try Data(contentsOf: folder.appending(path: "t.json")) == data)
        #expect(throws: ToolError.self) {
            try scope().resolveNewFile(folder.appending(path: "t.json").path, argument: "transcriptDestination")
        }
        #expect(throws: ToolError.self) { try SystemIntelligenceStore.writeNew(Data("x".utf8), to: destination) }
        #expect(try Data(contentsOf: folder.appending(path: "t.json")) == data)
    }

    @Test("A folder that does not exist is refused, and nothing is created")
    func missingFolder() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "sub/t.json").path
        #expect(throws: ToolError.destinationFolderMissing(path: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)) {
            try scope().resolveNewFile(path, argument: "transcriptDestination")
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "sub").path))
    }

    @Test("A symlink, a dangling one included, is judged by where it leads and never overwritten")
    func symlinks() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appending(path: "target.png")
        try Data("x".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link.png"), withDestinationURL: target)
        #expect(try scope().resolveForReading(folder.appending(path: "link.png").path, argument: "imageURL").path == target.resolvingSymlinksInPath().path)
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "dangling.json"), withDestinationURL: folder.appending(path: "nowhere.json"))
        #expect(throws: ToolError.self) {
            try scope().resolveNewFile(folder.appending(path: "dangling.json").path, argument: "transcriptDestination")
        }
        let destination = try scope().resolveNewFile(folder.appending(path: "fresh.json").path, argument: "transcriptDestination")
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "fresh.json"), withDestinationURL: folder.appending(path: "nowhere.json"))
        #expect(throws: ToolError.destinationExists(path: destination.path)) {
            try SystemIntelligenceStore.writeNew(Data("x".utf8), to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "nowhere.json").path))
    }

    @Test("A path that is not absolute is refused, and ~ is the user's home")
    func canonicalisation() throws {
        let resolver = SystemPathResolver()
        #expect(throws: ToolError.self) { try resolver.canonicalise("relative/a.png") }
        #expect(try resolver.canonicalise("~/").path == UserHome.path)
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = folder.appending(path: "real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: real)
        let resolved = try resolver.canonicalise(folder.appending(path: "link/../link/new.json").path)
        #expect(resolved.path == real.resolvingSymlinksInPath().appending(path: "new.json").path)
        #expect(!resolved.exists)
        #expect(resolved.parentIsDirectory)
    }

    @Test("A relative path is reported against the argument the caller used")
    func relativePathNamesTheArgument() {
        #expect(throws: ToolError.badArgument(name: "attachments[0].imageURL", reason: "'shot.png' is not absolute. Give a full path, or one starting with ~")) {
            try scope().resolveForReading("shot.png", argument: "attachments[0].imageURL")
        }
    }

    @Test("A file's own mode is told from the sandbox, and a missing file from both")
    func probeKinds() throws {
        let folder = try scratch()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: folder.appending(path: "locked.png").path)
            try? FileManager.default.removeItem(at: folder)
        }
        let locked = folder.appending(path: "locked.png")
        try Data("x".utf8).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        let resolver = SystemPathResolver()
        #expect(resolver.probe(locked.path) == .modeRefused)
        #expect(resolver.probe(folder.appending(path: "absent.png").path) == .missing)
        #expect(resolver.probe(folder.path) == .reachable)
        #expect(throws: ToolError.filePermissionRefused(path: locked.resolvingSymlinksInPath().path, writing: false)) {
            try scope().resolveForReading(locked.path, argument: "imageURL")
        }
    }

    @Test("A refusal by the sandbox is told from one by the file's own mode")
    func refusalKinds() {
        let sandbox = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)),
        ])
        let mode = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)),
        ])
        #expect(SystemPathResolver.refusal(of: sandbox, path: "/p", writing: true) == .macOSRefused(path: "/p", writing: true))
        #expect(SystemPathResolver.refusal(of: mode, path: "/p", writing: true) == .filePermissionRefused(path: "/p", writing: true))
        #expect(SystemPathResolver.refusal(of: NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError), path: "/p", writing: false) == nil)
    }

    private func drawnImage(in folder: URL) throws -> URL {
        let context = try #require(
            CGContext(
                data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let url = folder.appending(path: "drawn.png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test("An image is accepted when ImageIO decodes it, refused when it does not, and refused when it is too large")
    func imageValidation() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scope = scope()
        let drawn = try scope.resolveForReading(try drawnImage(in: folder).path, argument: "imageURL")
        try SystemIntelligenceStore.validateImage(drawn)

        let text = folder.appending(path: "not-an-image.png")
        try Data("plain text".utf8).write(to: text)
        let notImage = try scope.resolveForReading(text.path, argument: "imageURL")
        #expect(throws: ToolError.unreadableImage(path: notImage.path)) {
            try SystemIntelligenceStore.validateImage(notImage)
        }

        let large = folder.appending(path: "large.png")
        FileManager.default.createFile(atPath: large.path, contents: nil)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(SystemIntelligenceStore.largestImageBytes + 1))
        try handle.close()
        let oversized = try scope.resolveForReading(large.path, argument: "imageURL")
        #expect(throws: ToolError.self) { try SystemIntelligenceStore.validateImage(oversized) }
    }

    @Test("A transcript file that is not a transcript is refused with what it should have been")
    func transcriptValidation() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "t.json")
        try Data("{\"not\": \"a transcript\"}".utf8).write(to: file)
        let scoped = try scope().resolveForReading(file.path, argument: "transcript")
        #expect(throws: ToolError.unreadableTranscript(path: scoped.path, reason: "it is not a transcript JSON file")) {
            try SystemIntelligenceStore.readTranscript(scoped)
        }
    }
}
