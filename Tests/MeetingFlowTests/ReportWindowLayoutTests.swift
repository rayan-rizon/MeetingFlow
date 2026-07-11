import AppKit
import XCTest
@testable import MeetingFlow

final class ReportWindowLayoutTests: XCTestCase {
    func testReportExpandsDownwardWhileKeepingTopEdgeAnchored() {
        let current = NSRect(x: 200, y: 600, width: 860, height: 280)
        let visible = NSRect(x: 0, y: 0, width: 1_440, height: 900)

        let expanded = ReportWindowLayout.expandedFrame(from: current, within: visible)

        XCTAssertEqual(expanded.height, 640)
        XCTAssertEqual(expanded.maxY, current.maxY)
        XCTAssertEqual(expanded.width, current.width)
        XCTAssertEqual(expanded.minX, current.minX)
    }

    func testReportHeightStaysInsideSmallScreenVisibleFrame() {
        let current = NSRect(x: 80, y: 400, width: 600, height: 280)
        let visible = NSRect(x: 0, y: 0, width: 1_024, height: 600)

        let expanded = ReportWindowLayout.expandedFrame(from: current, within: visible)

        XCTAssertEqual(expanded.height, 560)
        XCTAssertGreaterThanOrEqual(expanded.minY, visible.minY + 20)
        XCTAssertLessThanOrEqual(expanded.maxY, visible.maxY - 20)
    }

    func testReportPresentationDoesNotShrinkAnAlreadyTallWindow() {
        let current = NSRect(x: 100, y: 100, width: 900, height: 700)
        let visible = NSRect(x: 0, y: 0, width: 1_440, height: 900)

        let expanded = ReportWindowLayout.expandedFrame(from: current, within: visible)

        XCTAssertEqual(expanded.height, current.height)
        XCTAssertEqual(expanded.maxY, current.maxY)
    }
}
