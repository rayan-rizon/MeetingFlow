import AppKit
import SwiftUI
import XCTest
@testable import MeetingFlow

@MainActor
final class NativeRecoveryRenderTests: XCTestCase {
    func testProductionRecoveryNoticesRenderAtSupportedWidths() throws {
        let suite = "NativeRecoveryRenderTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(TranscriptionRoutingMode.smartSaver.rawValue, forKey: "transcriptionRoutingMode")
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = WhisperState.shared
        let previous = (state.phase, state.failureMessage, state.isDownloading, state.isModelReady, state.canRepairDownload)
        defer {
            state.phase = previous.0; state.failureMessage = previous.1
            state.isDownloading = previous.2; state.isModelReady = previous.3; state.canRepairDownload = previous.4
        }
        let cases: [(String, String)] = [
            ("storage", RecoveryError.storage(requiredBytes: 4_000_000_000).localizedDescription),
            ("memory", RecoveryError.memory.localizedDescription),
            ("unsupported", RecoveryError.unsupportedModel.localizedDescription),
            ("download", RecoveryError.invalidModel.localizedDescription)
        ]
        for (name, message) in cases {
            state.phase = .failed; state.failureMessage = message
            state.canRepairDownload = name == "download"
            state.isDownloading = false; state.isModelReady = false
            for width in [640.0, 760.0, 900.0] {
                let view = ModelRecoveryNotice().defaultAppStorage(defaults).frame(width: width).padding(16)
                    .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.nsImage)
                XCTAssertGreaterThan(image.size.height, 80)
                if let folder = ProcessInfo.processInfo.environment["MF_RECOVERY_EVIDENCE_DIR"] {
                    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(Int(width)).png"))
                }
            }
        }
    }
}
