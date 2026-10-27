#if DEBUG
import Foundation
import XCTest
@testable import MeetingFlow

@MainActor
final class DebugURLActionsTests: XCTestCase {
    func testOpacityRetainsClampingAndIgnoresInvalidValues() {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "overlayOpacity")
        defer { defaults.set(original, forKey: "overlayOpacity") }
        let actions = DebugURLActions(settingsWindow: nil)
        for (input, expected) in [("-1", 0.2), ("0.65", 0.65), ("2", 1.0)] {
            let url = URL(string: "meetingflow://debug/opacity?v=\(input)")!
            actions.handle(DebugURLRequest(path: url.path, url: url))
            XCTAssertEqual(defaults.double(forKey: "overlayOpacity"), expected)
        }
        let invalid = URL(string: "meetingflow://debug/opacity?v=invalid")!
        actions.handle(DebugURLRequest(path: invalid.path, url: invalid))
        XCTAssertEqual(defaults.double(forKey: "overlayOpacity"), 1)
    }

    func testCombinedHistoryRoutesKeepTheirDistinctNotifications() {
        let recorder = DebugNotificationRecorder()
        let selected = NotificationCenter.default.addObserver(forName: .debugHistorySelect, object: nil, queue: nil) { note in
            let index = note.object as? Int
            MainActor.assumeIsolated { recorder.selected.append(index) }
        }
        let tabbed = NotificationCenter.default.addObserver(forName: .debugHistoryTab, object: nil, queue: nil) { note in
            let tab = note.object as? String
            MainActor.assumeIsolated { recorder.tabs.append(tab) }
        }
        defer {
            NotificationCenter.default.removeObserver(selected)
            NotificationCenter.default.removeObserver(tabbed)
        }
        let actions = DebugURLActions(settingsWindow: nil)
        for value in ["meetingflow://debug/history-select?index=3", "meetingflow://debug/history-tab?to=trash"] {
            let url = URL(string: value)!
            actions.handle(DebugURLRequest(path: url.path, url: url))
        }
        XCTAssertEqual(recorder.selected, [3])
        XCTAssertEqual(recorder.tabs, ["trash"])
    }

    func testReplyModeSettingsRetainSeparateOptionalQueryItems() {
        let defaults = UserDefaults.standard
        let keys = [ReplyMode.defaultsKey, ReplyMode.answerAfterPauseKey, ReplyMode.pauseSecondsKey]
        let originals = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, originals) { defaults.set(value, forKey: key) } }
        let actions = DebugURLActions(settingsWindow: nil)
        let url = URL(string: "meetingflow://debug/reply-mode?mode=everything&pause=1&seconds=3")!
        actions.handle(DebugURLRequest(path: url.path, url: url))
        XCTAssertEqual(defaults.string(forKey: ReplyMode.defaultsKey), "everything")
        XCTAssertTrue(defaults.bool(forKey: ReplyMode.answerAfterPauseKey))
        XCTAssertEqual(defaults.double(forKey: ReplyMode.pauseSecondsKey), 3)
        let invalid = URL(string: "meetingflow://debug/reply-mode?mode=invalid")!
        actions.handle(DebugURLRequest(path: invalid.path, url: invalid))
        XCTAssertEqual(defaults.string(forKey: ReplyMode.defaultsKey), "everything")
        XCTAssertTrue(defaults.bool(forKey: ReplyMode.answerAfterPauseKey))
    }

    func testUnknownActionsDoNotApplyOtherRoutesQueryValues() {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "overlayOpacity")
        defer { defaults.set(original, forKey: "overlayOpacity") }
        defaults.set(0.75, forKey: "overlayOpacity")
        let url = URL(string: "meetingflow://debug/unknown?v=0.2")!
        DebugURLActions(settingsWindow: nil).handle(DebugURLRequest(path: url.path, url: url))
        XCTAssertEqual(defaults.double(forKey: "overlayOpacity"), 0.75)
    }
}

@MainActor
private final class DebugNotificationRecorder {
    var selected: [Int?] = []
    var tabs: [String?] = []
}
#endif
