// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AgentTokenHUD",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "AgentTokenCore",
            targets: ["AgentTokenCore"]
        ),
        .executable(
            name: "AgentTokenHUD",
            targets: ["AgentTokenHUD"]
        )
    ],
    targets: [
        .target(
            name: "AgentTokenCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices")
            ]
        ),
        .executableTarget(
            name: "AgentTokenHUD",
            dependencies: ["AgentTokenCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AppIntents"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "AgentTokenCoreTests",
            dependencies: ["AgentTokenCore"]
        )
    ]
)
