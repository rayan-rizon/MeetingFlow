// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MeetingFlow",
    platforms: [
        .macOS(.v14),
        .macCatalyst(.v16)
    ],
    products: [
        .executable(name: "MeetingFlow", targets: ["MeetingFlow"])
    ],
    dependencies: [
        .package(url: "https://github.com/stephencelis/SQLite.swift.git", from: "0.15.3"),
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.9.0"),
        .package(url: "https://github.com/getsentry/sentry-cocoa.git", from: "8.40.0"),
        .package(path: "./shared/bindings/swift/MeetingFlowCore")
    ],
    targets: [
        .executableTarget(
            name: "MeetingFlow",
            dependencies: [
                .product(name: "SQLite", package: "SQLite.swift"),
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "Sentry", package: "sentry-cocoa"),
                .product(name: "MeetingFlowCore", package: "MeetingFlowCore")
            ],
            path: "Sources/MeetingFlow",
            exclude: ["Info.plist"],
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                // Opt into Accelerate's current ILP64-capable CBLAS headers.
                // The legacy interface is deprecated in the macOS 27 SDK.
                .unsafeFlags([
                    "-Xcc", "-DACCELERATE_NEW_LAPACK",
                    "-Xcc", "-DACCELERATE_LAPACK_ILP64"
                ])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-F", "-Xlinker", "shared/bindings/swift/MeetingFlowCore",
                    "-Xlinker", "-w"
                ])
            ]
        ),
        .testTarget(
            name: "MeetingFlowTests",
            dependencies: ["MeetingFlow"],
            path: "Tests/MeetingFlowTests",
            exclude: ["Golden"]
        )
    ],
    swiftLanguageModes: [.v6]
)
