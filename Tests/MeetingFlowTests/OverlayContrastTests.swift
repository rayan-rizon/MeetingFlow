import XCTest
import SwiftUI
@testable import MeetingFlow

/// Secondary text on the overlay and bar must hold 4.5:1 against its real
/// backing, and the answer text 7:1, whatever colour sits behind the window.
final class OverlayContrastTests: XCTestCase {
    private typealias RGB = OverlayInk.RGB
    private let white = RGB(r: 1, g: 1, b: 1)
    private let black = RGB(r: 0, g: 0, b: 0)
    private let mid = RGB(r: 0.5, g: 0.5, b: 0.5)

    /// The panel's backing at the lowest slider value, over the worst page.
    private func backing(dark: Bool, behind: RGB, sliderOpacity: Double = OverlaySurface.opacityRange.lowerBound) -> RGB {
        let scheme: ColorScheme = dark ? .dark : .light
        let alpha = max(
            OverlaySurface.surfaceAlpha(sliderOpacity),
            OverlaySurface.readingSurfaceAlpha(sliderOpacity, colorScheme: scheme)
        )
        return OverlayInk.composite(OverlayInk.backingRGB(dark: dark), alpha: alpha, over: behind)
    }

    /// Quiet button fill on top of the backing (white-ish in dark, black-ish in light),
    /// plus the keycap's own fill.
    private func onQuietButton(_ base: RGB, dark: Bool) -> RGB {
        let tint = dark ? white : black
        let buttonAlpha = dark ? 0.16 : 0.12   // hovered quiet fill
        let withButton = OverlayInk.composite(tint, alpha: buttonAlpha, over: base)
        return OverlayInk.composite(tint, alpha: dark ? 0.08 : 0.06, over: withButton)
    }

    func testBodyTextIsAtLeast7to1AtTheLowestSliderValue() {
        for dark in [true, false] {
            for behind in [white, black, mid] {
                let bg = backing(dark: dark, behind: behind)
                let ratio = OverlayInk.contrastRatio(OverlayInk.primaryRGB(dark: dark), bg)
                XCTAssertGreaterThanOrEqual(ratio, 7, "body dark=\(dark) behind=\(behind): \(ratio)")
            }
        }
    }

    func testSecondaryTextIsAtLeast4_5to1OnTheBacking() {
        for dark in [true, false] {
            for behind in [white, black, mid] {
                let bg = backing(dark: dark, behind: behind)
                // Q line, ticker (old words), pager, status chip, moment row.
                let secondary = OverlayInk.contrastRatio(OverlayInk.secondaryRGB(dark: dark), bg)
                XCTAssertGreaterThanOrEqual(secondary, 4.5, "secondary dark=\(dark) behind=\(behind): \(secondary)")
                // Live ticker words are brighter than the committed ones.
                let live = OverlayInk.contrastRatio(OverlayInk.liveRGB(dark: dark), bg)
                XCTAssertGreaterThanOrEqual(live, secondary, "live words stay brighter")
                XCTAssertGreaterThanOrEqual(live, 7)
            }
        }
    }

    func testKeycapTextIsAtLeast4_5to1OnAHoveredQuietButton() {
        for dark in [true, false] {
            for behind in [white, black, mid] {
                let bg = onQuietButton(backing(dark: dark, behind: behind), dark: dark)
                let ratio = OverlayInk.contrastRatio(OverlayInk.keycapRGB(dark: dark), bg)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "keycap dark=\(dark) behind=\(behind): \(ratio)")
                let label = OverlayInk.contrastRatio(OverlayInk.primaryRGB(dark: dark), bg)
                XCTAssertGreaterThanOrEqual(label, 4.5, "button label dark=\(dark) behind=\(behind): \(label)")
            }
        }
    }

    func testReadingBackingFloorIsRaised() {
        let low = OverlaySurface.opacityRange.lowerBound
        XCTAssertGreaterThanOrEqual(OverlaySurface.readingSurfaceAlpha(low), 0.8)
        XCTAssertGreaterThanOrEqual(OverlaySurface.readingSurfaceAlpha(low, colorScheme: .dark), 0.8)
        XCTAssertGreaterThanOrEqual(OverlaySurface.readingSurfaceAlpha(low, colorScheme: .light), 0.85)
    }

    func testOverlayAppearanceMatchesTheSystemByDefault() {
        let suite = UserDefaults(suiteName: "OverlayContrastTests-\(UUID().uuidString)")!
        XCTAssertEqual(OverlayAppearance.current(defaults: suite), .system)
        suite.set("system", forKey: OverlayAppearance.storageKey)
        XCTAssertEqual(OverlayAppearance.current(defaults: suite), .system)
        XCTAssertNil(OverlayAppearance.system.nsAppearance)
        XCTAssertNotNil(OverlayAppearance.dark.nsAppearance)
        XCTAssertEqual(OverlayAppearance.dark.colorScheme, .dark)
    }
}
