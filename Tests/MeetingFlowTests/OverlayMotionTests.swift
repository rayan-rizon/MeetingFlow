import AppKit
import SwiftUI
import XCTest
@testable import MeetingFlow

@MainActor
final class OverlayMotionTests: XCTestCase {
    func testCopyConfirmationShowsThenPutsItselfBack() async throws {
        let copy = CopyConfirmation(hold: .milliseconds(60))
        XCTAssertFalse(copy.isShown)
        copy.flash()
        XCTAssertTrue(copy.isShown)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(copy.isShown)
    }

    func testSecondCopyRestartsTheHoldInsteadOfBeingCutShort() async throws {
        let copy = CopyConfirmation(hold: .milliseconds(200))
        copy.flash()
        try await Task.sleep(for: .milliseconds(120))
        copy.flash()
        // 240ms after the first copy: its own timer would have fired by now.
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(copy.isShown)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(copy.isShown)
    }

    func testResetClearsAtOnceAndStaysCleared() async throws {
        let copy = CopyConfirmation(hold: .milliseconds(60))
        copy.flash()
        copy.reset()
        XCTAssertFalse(copy.isShown)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(copy.isShown)
    }

    func testCopyLabelRendersBothStatesAndTheConfirmationIsWider() throws {
        func render(_ copied: Bool) throws -> NSImage {
            let view = CopyConfirmationLabel(isCopied: copied, idle: "Copy notes")
                .font(.system(size: 13, weight: .medium))
                .padding(8)
                .background(Color(nsColor: .windowBackgroundColor))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            try save(image, name: "copy-\(copied ? "done" : "idle")")
            return image
        }
        let idle = try render(false)
        let done = try render(true)
        XCTAssertGreaterThan(idle.size.width, 40)
        XCTAssertGreaterThan(done.size.width, 40)
    }

    func testPressStyleRendersAtRestWithoutShrinkingTheLabel() throws {
        let view = Button {} label: {
            Image(systemName: "xmark").frame(width: 20, height: 20)
        }
        .buttonStyle(.overlayPress)
        let image = try XCTUnwrap(ImageRenderer(content: view).nsImage)
        XCTAssertEqual(image.size.width, 20, accuracy: 0.5)
        XCTAssertEqual(image.size.height, 20, accuracy: 0.5)
    }

    private func save(_ image: NSImage, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["MF_MOTION_EVIDENCE_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
