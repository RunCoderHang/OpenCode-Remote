// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "OpenCodeRemote",
    platforms: [
        .macOS(.v13),
        .iOS(.v16)
    ],
    products: [
        .library(name: "OpenCodeRemoteCore", targets: ["OpenCodeRemoteCore"]),
        .library(name: "OpenCodeRemoteUI", targets: ["OpenCodeRemoteUI"]),
        .executable(name: "OpenCodeRemote", targets: ["OpenCodeRemoteApp"])
    ],
    targets: [
        .target(
            name: "OpenCodeRemoteCore",
            path: "Sources/OpenCodeRemoteCore"
        ),
        .target(
            name: "OpenCodeRemoteUI",
            dependencies: ["OpenCodeRemoteCore"],
            path: "Sources/OpenCodeRemoteUI"
        ),
        .executableTarget(
            name: "OpenCodeRemoteApp",
            dependencies: ["OpenCodeRemoteCore", "OpenCodeRemoteUI"],
            path: "Sources/OpenCodeRemoteApp"
        ),
        .testTarget(
            name: "OpenCodeRemoteCoreTests",
            dependencies: ["OpenCodeRemoteCore"],
            path: "Tests/OpenCodeRemoteCoreTests"
        )
    ]
)
