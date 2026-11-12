import XCTest
@testable import MeetingFlow

final class OverlayComposerTests: XCTestCase {
    func testDefaultsAreSeeThroughAndStandardSize() {
        XCTAssertEqual(OverlaySurface.defaultOpacity, 0.35)
        XCTAssertEqual(OverlaySurface.defaultFontSize, 14)
        XCTAssertTrue(OverlaySurface.opacityRange.contains(OverlaySurface.defaultOpacity))
        XCTAssertTrue(OverlaySurface.fontSizeRange.contains(OverlaySurface.defaultFontSize))
    }

    /// The slider must visibly change the panel across its whole range: the
    /// frosted layer used to stay at full strength whatever the value.
    func testOpacityFadesTheFrostedLayer() {
        XCTAssertEqual(OverlaySurface.materialOpacity(1.0), 0.5, accuracy: 0.001, "never fully frosted")
        XCTAssertEqual(OverlaySurface.materialOpacity(0.5), 0, accuracy: 0.001, "no blur at 50%")
        XCTAssertEqual(OverlaySurface.materialOpacity(0.2), 0, accuracy: 0.001, "no blur at the see-through end")
        XCTAssertEqual(OverlaySurface.materialOpacity(0.4), 0, accuracy: 0.001)
        XCTAssertLessThan(OverlaySurface.surfaceAlpha(0.2), 0.2)
        XCTAssertLessThan(OverlaySurface.surfaceAlpha(0.5), 0.5)
        XCTAssertGreaterThanOrEqual(OverlaySurface.surfaceAlpha(1.0), 0.7)
        XCTAssertGreaterThanOrEqual(OverlaySurface.readingSurfaceAlpha(0.2), 0.8, "text stays readable at the lowest setting")
        XCTAssertGreaterThanOrEqual(OverlaySurface.readingSurfaceAlpha(0.2, colorScheme: .light), 0.85,
                                    "the floor was raised so the page behind cannot push text under 4.5:1")
        XCTAssertLessThanOrEqual(OverlaySurface.readingSurfaceAlpha(1.0, colorScheme: .light), 0.97)
        XCTAssertGreaterThan(OverlaySurface.readingBlurOpacity(0.2), OverlaySurface.readingBlurOpacity(1.0),
                             "blur carries legibility where the tint is thinnest")
        XCTAssertLessThan(OverlaySurface.materialOpacity(0.5), OverlaySurface.materialOpacity(0.8))
        XCTAssertEqual(OverlaySurface.weight(0.05), 0, "values below the range clamp")
        XCTAssertEqual(OverlaySurface.weight(3), 1)
    }

    /// AppKit counts y up from the bottom of the main screen; ScreenCaptureKit
    /// counts down from the display's top. A mix-up captures the wrong strip.
    func testSelectedAreaMapsToTheDisplaysOwnCoordinates() {
        let main = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        XCTAssertEqual(AreaCaptureService.displayLocalRect(CGRect(x: 100, y: 969, width: 300, height: 150), screenFrame: main),
                       CGRect(x: 100, y: 50, width: 300, height: 150))
        let secondary = CGRect(x: 1800, y: -200, width: 1920, height: 1080)
        XCTAssertEqual(AreaCaptureService.displayLocalRect(CGRect(x: 1900, y: 780, width: 200, height: 80), screenFrame: secondary),
                       CGRect(x: 100, y: 20, width: 200, height: 80), "top at 880, area top at 860")
    }

    func testScreenshotQuestionsAskForASayableAnswer() {
        XCTAssertTrue(ResponsePrompts.screenshotInstruction.contains("Use only what the image shows"))
    }

    func testMeetingShortcutsDoNotCollide() {
        let codes = MeetingShortcut.refineKeyCodes + [MeetingShortcut.noteKeyCode, MeetingShortcut.answerNowKeyCode,
                                                     MeetingShortcut.selectAreaKeyCode]
        XCTAssertEqual(Set(codes).count, codes.count)
        // ⌥⌘S (capture, key code 1) and ⌥⌘P (click-through, 35) stay registered all day.
        XCTAssertFalse(codes.contains(1))
        XCTAssertFalse(codes.contains(35))
    }

    func testEveryCaptureShortcutIsDistinctFromEveryOtherOverlayShortcut() {
        // All ⌥⌘ combinations the overlay can hold at once: always-on, meeting-only
        // and capture-panel-only. Arrows (123–126) move the overlay.
        let alwaysOn: [UInt32] = [1, 35, MeetingShortcut.selectAreaKeyCode, MeetingShortcut.recaptureKeyCode, 123, 124, 125, 126]
        let meeting = MeetingShortcut.refineKeyCodes + [MeetingShortcut.noteKeyCode, MeetingShortcut.answerNowKeyCode]
        // Scrolling is ⌥ + an arrow, not ⌥⌘, so it is not in this set.
        let panel = [MeetingShortcut.panelTabKeyCode]
        let all = alwaysOn + meeting + panel
        XCTAssertEqual(Set(all).count, all.count, "two overlay shortcuts share a key")
    }
}
