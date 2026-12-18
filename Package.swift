// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-intelligence-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "IntelligenceMCPCore"),
        .executableTarget(
            name: "apple-intelligence-mcp",
            dependencies: ["IntelligenceMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "IntelligenceMCPCoreTests", dependencies: ["IntelligenceMCPCore"]),
    ]
)
