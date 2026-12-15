// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClaudePanel",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "Vendor/SwiftTerm")
    ],
    targets: [
        .executableTarget(
            name: "ClaudePanel",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ],
            path: "Sources/ClaudePanel"
        )
    ]
)
