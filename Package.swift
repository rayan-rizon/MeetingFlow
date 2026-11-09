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
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.6.0"),
        .package(path: "./shared/bindings/swift/MeetingFlowCore")
    ],
    targets: [
        // Catches Objective-C exceptions that Swift cannot (AVAudioEngine raises
        // them for an unusable microphone).
        .target(name: "ObjCExceptionCatcher", path: "Sources/ObjCExceptionCatcher"),
        .executableTarget(
            name: "MeetingFlow",
            dependencies: [
                "ObjCExceptionCatcher",
                .product(name: "SQLite", package: "SQLite.swift"),
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "Sentry", package: "sentry-cocoa"),
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "MeetingFlowCore", package: "MeetingFlowCore")
            ],
            path: "Sources/MeetingFlow",
            // The ggml model is unreferenced (WhisperKit downloads its own
            // CoreML weights) and added ~148MB to every shipped build; the
            // entitlements file is a signing input, not a runtime resource.
            exclude: [
                "Info.plist",
                "Resources/Models",
                "Resources/MeetingFlow.entitlements"
            ],
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                // Opt into Accelerate's current ILP64-capable CBLAS headers.
                // The legacy interface is deprecated in the macOS 27 SDK.
                .unsafeFlags([
                    "-Xcc", "-DACCELERATE_NEW_LAPACK",
                    "-Xcc", "-DACCELERATE_LAPACK_ILP64",
                    // Swift 6 inserts a runtime "on the main actor?" check into
                    // every main-actor closure handed to a pre-concurrency API.
                    // On macOS 27.0.1 with the 6.4 toolchain that check itself
                    // crashes (EXC_BAD_ACCESS in SerialExecutor._isSameExecutor)
                    // from SwiftUI TimelineView redraws on the main thread, which
                    // took the app down mid-meeting. Compile-time isolation
                    // checking is unchanged; only the runtime trap is removed.
                    "-Xfrontend", "-disable-dynamic-actor-isolation"
                ])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-F", "-Xlinker", "shared/bindings/swift/MeetingFlowCore",
                    // Sparkle.framework is embedded in Contents/Frameworks.
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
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
