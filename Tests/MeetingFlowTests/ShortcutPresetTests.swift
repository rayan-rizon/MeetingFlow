import Carbon.HIToolbox
import XCTest
@testable import MeetingFlow

final class ShortcutPresetTests: XCTestCase {
    private var suite: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "ShortcutPresetTests.\(UUID().uuidString)"
        suite = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        suite.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testAnUntouchedInstallIsTheDefaultPreset() {
        XCTAssertEqual(ShortcutPreset.current(defaults: suite), .standard)
    }

    func testFunctionKeysApplyInOneStepAndGoBack() {
        XCTAssertEqual(ShortcutPreset.functionKeys.apply(defaults: suite), [])
        XCTAssertEqual(ShortcutPreset.current(defaults: suite), .functionKeys)
        XCTAssertEqual(ShortcutStore.binding(for: "answerNow", defaults: suite)?.label, "F6")
        XCTAssertEqual(ShortcutStore.binding(for: "pause", defaults: suite)?.label, "F10")
        // Keys the preset does not name keep their default.
        XCTAssertEqual(ShortcutStore.binding(for: "copy", defaults: suite)?.label, "⌥⌘C")

        ShortcutPreset.standard.apply(defaults: suite)
        XCTAssertEqual(ShortcutPreset.current(defaults: suite), .standard)
        XCTAssertEqual(ShortcutStore.binding(for: "answerNow", defaults: suite)?.label, "⌥↩")
    }

    func testEveryPresetKeyIsSafeOnItsOwn() {
        for preset in ShortcutPreset.allCases {
            for (id, binding) in preset.bindings {
                XCTAssertNil(binding.systemError(), "\(preset) \(id)")
                XCTAssertTrue(binding.isFunctionKey, "\(preset) \(id)")
            }
            let keys = Array(preset.bindings.values)
            XCTAssertEqual(Set(keys).count, keys.count, "\(preset) uses one key twice")
        }
    }

    func testAKeyChangedByHandReadsAsCustom() {
        ShortcutPreset.functionKeys.apply(defaults: suite)
        let other = ShortcutBinding(keyCode: UInt32(kVK_F12), carbonModifiers: 0, keyLabel: "F12")
        XCTAssertNil(ShortcutStore.set(other, for: "note", defaults: suite))
        XCTAssertNil(ShortcutPreset.current(defaults: suite))
    }

    func testScrollingIsOptionAndAnArrowAndClashesWithNothing() {
        let all = ShortcutCatalog.all(defaults: suite)
        let scroll = all.first { $0.id == "scroll" }
        XCTAssertEqual(scroll?.keys, ["⌥", "↓ ↑"])
        XCTAssertEqual(scroll?.chords.first?.modifiers, UInt32(optionKey))
        let chords = all.flatMap(\.chords)
        XCTAssertEqual(Set(chords).count, chords.count)
    }

    func testAlternatesIsTheNumberAfterTheRefineChips() {
        let all = ShortcutCatalog.all(defaults: suite)
        XCTAssertEqual(all.first { $0.id == "alternates" }?.label, "⌥⌘6")
        XCTAssertEqual(MeetingShortcut.alternatesNumber, MeetingShortcut.refineKeyCodes.count + 1)
        XCTAssertFalse(MeetingShortcut.refineKeyCodes.contains(MeetingShortcut.alternatesKeyCode))
        // The numbers show on the chips, so the hold-⌥⌘ strip does not list refine again.
        XCTAssertNil(ShortcutHintStrip.shortTitle("alternates"))
    }
}
