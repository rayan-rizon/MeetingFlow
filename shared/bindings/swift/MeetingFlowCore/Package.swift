// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MeetingFlowCore",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "MeetingFlowCore",
            targets: ["MeetingFlowCore"]
        ),
    ],
    targets: [
        .target(
            name: "MeetingFlowCore",
            dependencies: ["MeetingFlowCoreBinary"],
            path: "Sources/MeetingFlowCore"
        ),
        .binaryTarget(
            name: "MeetingFlowCoreBinary",
            path: "MeetingFlowCoreFFI.xcframework"
        ),
    ]
)
