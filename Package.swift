// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Portside",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Portside", targets: ["Portside"])
    ],
    targets: [
        .target(
            name: "CProcShim",
            path: "Sources/CProcShim",
            publicHeadersPath: "include"
        ),
        // Version ranges, Node release selection and the runtime installer.
        // Kept apart from the app so they can be tested without a UI.
        .target(
            name: "NodeSupport",
            path: "Sources/NodeSupport"
        ),
        .executableTarget(
            name: "Portside",
            dependencies: ["CProcShim", "NodeSupport"],
            path: "Sources/Portside",
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "NodeSupportTests",
            dependencies: ["NodeSupport"],
            path: "Tests/NodeSupportTests"
        )
    ]
)
