import XCTest
import AppKit
@testable import MeetingFlow

/// The Settings sidebar was unusable: clicking a row selected the row below it,
/// and the bottom row did nothing at all.
///
/// Cause: the window carried `.fullSizeContentView`, which extends the content
/// view under the title bar. `NavigationSplitView` compensates by insetting its
/// sidebar's safe area — but SwiftUI applied that inset when *drawing* the rows
/// and not to their interactive geometry, so every hit target sat ~28pt (one
/// full row) above the row on screen.
///
/// Measured in the running app before the fix — accessibility frames against
/// rendered positions, both in the window's own coordinate space:
///
///     row                    drawn centre   hit-test centre   delta
///     Interview Setup             83              54          -29
///     Audio & Models             118              90          -28
///     Overlay & Assistance       155             126          -29
///     Mobile Sync                190             162          -28
///     History & Data             225             197          -28
///     Subscription               260             232          -28
///
/// Controls in the detail pane were unaffected, which is what isolated this to
/// the split view's sidebar rather than to the window or the rows themselves.
///
/// Hit-testing cannot be exercised in a unit test, so this pins the cause.
@MainActor
final class SettingsWindowChromeTests: XCTestCase {

    func testSettingsWindowDoesNotExtendContentUnderTheTitleBar() {
        XCTAssertFalse(
            AppDelegate.settingsWindowStyleMask.contains(.fullSizeContentView),
            """
            `.fullSizeContentView` desynchronises the NavigationSplitView \
            sidebar's drawn rows from their click targets, which made every \
            settings tab select its neighbour. Keep the title bar out of the \
            content view; `titlebarAppearsTransparent` preserves the look.
            """
        )
    }

    func testSettingsWindowKeepsTheChromeItNeeds() {
        // Removing `.fullSizeContentView` must not quietly cost the window its
        // title bar, close button, or the ability to be resized — the settings
        // pages are long and several need a taller window than the default.
        for required: NSWindow.StyleMask in [.titled, .closable, .miniaturizable, .resizable] {
            XCTAssertTrue(
                AppDelegate.settingsWindowStyleMask.contains(required),
                "settings window lost required chrome: \(required)"
            )
        }
    }

    /// Every sidebar row must resolve to a distinct destination. A duplicated
    /// raw value would make two rows collapse onto one `ForEach` identity and
    /// reintroduce "clicking this tab opens that one" by a different route.
    func testEverySidebarRowIsDistinctlyIdentified() {
        let tabs = SettingsView.SettingsTab.allCases
        XCTAssertEqual(Set(tabs.map(\.rawValue)).count, tabs.count, "duplicate tab raw values")
        XCTAssertEqual(Set(tabs.map(\.displayName)).count, tabs.count, "two rows share a label")
        XCTAssertEqual(Set(tabs.map(\.icon)).count, tabs.count, "two rows share an icon")
    }

    /// Deep links (`meetingflow://settings/<tab>`, the locked-camera and
    /// warning-banner buttons) resolve by `rawValue`, while the sidebar renders
    /// `displayName`. Where those differ, a caller that passes the visible label
    /// silently lands on the default tab instead.
    func testEveryTabIsReachableByTheIdentifierDeepLinksUse() {
        for tab in SettingsView.SettingsTab.allCases {
            XCTAssertEqual(
                SettingsView.SettingsTab(rawValue: tab.rawValue),
                tab,
                "\(tab) is not reachable by its own raw value"
            )
        }
        // The one row whose label deliberately differs from its identifier.
        XCTAssertEqual(SettingsView.SettingsTab.appearance.rawValue, "Appearance")
        XCTAssertEqual(SettingsView.SettingsTab.appearance.displayName, "Overlay & Assistance")
        XCTAssertNil(
            SettingsView.SettingsTab(rawValue: "Overlay & Assistance"),
            "the display name must not be mistaken for a working deep-link identifier"
        )
    }

    func testEverySettingsDestinationHasPageContext() {
        for tab in SettingsView.SettingsTab.allCases {
            XCTAssertFalse(tab.subtitle.isEmpty, "\(tab) is missing its page summary")
        }

        XCTAssertTrue(SettingsView.SettingsTab.historyAndData.rendersOwnHeader)
        XCTAssertTrue(SettingsView.SettingsTab.subscription.rendersOwnHeader)
        XCTAssertFalse(SettingsView.SettingsTab.interviewSetup.rendersOwnHeader)
        XCTAssertFalse(SettingsView.SettingsTab.audioAndModels.rendersOwnHeader)
        XCTAssertFalse(SettingsView.SettingsTab.appearance.rendersOwnHeader)
        XCTAssertFalse(SettingsView.SettingsTab.mobileSync.rendersOwnHeader)
    }
}
