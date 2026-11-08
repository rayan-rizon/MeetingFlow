import AppKit
import SwiftUI
import XCTest
@testable import MeetingFlow

/// `FlowLayout` is asked for its ideal size whenever a parent measures it without
/// a width (`fixedSize`, transitions, stacks sizing their children). It used to
/// answer with an infinite width, which AppKit's layout rejects with an exception
/// that crashed setup the moment a use case's summary chips appeared.
@MainActor
final class FlowLayoutTests: XCTestCase {

    private func chips() -> some View {
        FlowLayout(spacing: 6, alignment: .center) {
            ForEach(["Interview", "Software Engineer · 3–5 yrs", "Answers in English", "Hearing English"], id: \.self) {
                Text($0).padding(.horizontal, 11).padding(.vertical, 4)
            }
        }
    }

    func testIdealSizeIsFiniteWhenNoWidthIsProposed() {
        let host = NSHostingView(rootView: chips().fixedSize())
        let size = host.fittingSize
        XCTAssertTrue(size.width.isFinite && size.height.isFinite, "got \(size)")
        XCTAssertGreaterThan(size.width, 100)
    }

    func testWrapsWithinAProposedWidth() {
        let host = NSHostingView(rootView: chips().frame(width: 220))
        let size = host.fittingSize
        XCTAssertEqual(size.width, 220, accuracy: 0.5)
        XCTAssertTrue(size.height.isFinite && size.height > 30, "should wrap onto several rows: \(size)")
    }

    func testPlacementStaysFiniteWhenBoundsAreUnbounded() {
        let host = NSHostingView(rootView: chips().fixedSize())
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.frame.width.isFinite)
    }
}
