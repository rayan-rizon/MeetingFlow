import Carbon.HIToolbox
import XCTest
@testable import MeetingFlow

final class ShortcutCatalogTests: XCTestCase {
    private var suite: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "ShortcutCatalogTests.\(UUID().uuidString)"
        suite = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        suite.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private let option = UInt32(optionKey)
    private let command = UInt32(cmdKey)
    private let control = UInt32(controlKey)

    private func binding(_ code: Int, _ mods: UInt32, _ label: String) -> ShortcutBinding {
        ShortcutBinding(keyCode: UInt32(code), carbonModifiers: mods, keyLabel: label)
    }

    // MARK: Catalog

    func testNoTwoShortcutsShareAKey() {
        let chords = ShortcutCatalog.all(defaults: suite).flatMap(\.chords)
        XCTAssertEqual(Set(chords).count, chords.count, "two shortcuts share a key and modifiers")
    }

    func testEveryShortcutIsListedWithKeysAndAScope() {
        let all = ShortcutCatalog.all(defaults: suite)
        for scope in ShortcutScope.allCases {
            XCTAssertFalse(all.filter { $0.scope == scope }.isEmpty, "\(scope) has no shortcuts")
        }
        for entry in all {
            XCTAssertFalse(entry.title.isEmpty, entry.id)
            XCTAssertFalse(entry.keys.isEmpty, entry.id)
        }
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "duplicate catalog id")
    }

    func testEveryRebindableShortcutHasADefaultAndAHandlerID() {
        let rebindable = ShortcutCatalog.all(defaults: suite).filter(\.isRebindable)
        XCTAssertFalse(rebindable.isEmpty)
        let ids = rebindable.compactMap(\.hotKeyID)
        XCTAssertEqual(ids.count, rebindable.count, "a rebindable shortcut has no hotkey id")
        XCTAssertEqual(Set(ids).count, ids.count, "two shortcuts share a hotkey id")
        for entry in rebindable {
            XCTAssertNotNil(ShortcutCatalog.defaultBinding(for: entry.id), entry.id)
        }
    }

    func testTheMeetingBasicsHaveTheirDefaultKeys() {
        let all = ShortcutCatalog.all(defaults: suite)
        func label(_ id: String) -> String? { all.first { $0.id == id }?.label }
        XCTAssertEqual(label("startStop"), "⌥⌘G")
        XCTAssertEqual(label("cheatSheet"), "⌥⌘/")
        XCTAssertEqual(label("copy"), "⌥⌘C")
        XCTAssertEqual(label("pause"), "⌥⌘L")
        XCTAssertEqual(label("answerNow"), "⌥↩")
        XCTAssertEqual(label("selectArea"), "⌥⇥")
        XCTAssertEqual(label("capture"), "⌥⌘S")
        XCTAssertEqual(all.first { $0.id == "startStop" }?.scope, .anytime)
        XCTAssertEqual(all.first { $0.id == "copy" }?.scope, .meeting)
    }

    func testTheTwoMostUsedShortcutsAreOneModifierAndOneKey() {
        for id in ["answerNow", "selectArea"] {
            let binding = ShortcutCatalog.defaultBinding(for: id)!
            XCTAssertEqual(binding.carbonModifiers, option, id)
            XCTAssertFalse(binding.isPrintable, "\(id) must be a key that types nothing")
        }
    }

    func testNoDefaultTakesAKeyMacOSOwns() {
        let used = Set(ShortcutCatalog.all(defaults: suite).flatMap(\.chords))
        let mask = ShortcutBinding.optionCommandMask
        // ⌥⌘M minimize all, ⌥⌘D Dock, ⌥⌘H hide others, ⌥⌘Space Finder search, ⌥⌘W close all.
        for code in [46, 2, 4, 49, 13] {
            XCTAssertFalse(used.contains(ShortcutChord(keyCode: UInt32(code), modifiers: mask)), "key \(code)")
        }
    }

    func testEveryToggleBindingHasMatchingKeyCapsAndDisplayName() {
        for binding in ToggleHotkeyBinding.allCases {
            XCTAssertEqual(binding.keyCaps.joined(), binding.displayName.replacingOccurrences(of: " ", with: ""), "\(binding)")
        }
    }

    // MARK: Rebinding

    func testYouCanMoveAnswerNowToAnEasierKey() {
        let controlOptionReturn = binding(kVK_Return, control | option, "↩")
        XCTAssertNil(ShortcutStore.set(controlOptionReturn, for: "answerNow", defaults: suite))
        XCTAssertEqual(ShortcutStore.binding(for: "answerNow", defaults: suite), controlOptionReturn)
        XCTAssertEqual(ShortcutCatalog.all(defaults: suite).first { $0.id == "answerNow" }?.label, "⌃⌥↩")
        XCTAssertTrue(ShortcutStore.isCustomized("answerNow", defaults: suite))

        ShortcutStore.reset("answerNow", defaults: suite)
        XCTAssertEqual(ShortcutCatalog.all(defaults: suite).first { $0.id == "answerNow" }?.label, "⌥↩")
    }

    func testFunctionKeysNeedNoModifier() {
        XCTAssertNil(ShortcutStore.set(binding(kVK_F8, 0, "F8"), for: "capture", defaults: suite))
        XCTAssertEqual(ShortcutCatalog.all(defaults: suite).first { $0.id == "capture" }?.label, "F8")
    }

    func testSettingTheDefaultBackClearsTheOverride() {
        _ = ShortcutStore.set(binding(kVK_F8, 0, "F8"), for: "capture", defaults: suite)
        XCTAssertNil(ShortcutStore.set(ShortcutCatalog.defaultBinding(for: "capture")!, for: "capture", defaults: suite))
        XCTAssertFalse(ShortcutStore.isCustomized("capture", defaults: suite))
    }

    func testAKeyWithNoModifierIsRefused() {
        XCTAssertEqual(ShortcutStore.validate(binding(kVK_ANSI_S, 0, "S"), for: "capture", defaults: suite), .needsModifier)
        XCTAssertEqual(ShortcutStore.validate(binding(kVK_Return, 0, "↩"), for: "answerNow", defaults: suite), .needsModifier)
    }

    func testALetterOnASingleModifierIsRefusedBecauseItWouldBlockTyping() {
        // ⌥S types ß; ⌃A is "start of line" in every text field; ⇧⌥ types symbols.
        XCTAssertEqual(ShortcutStore.validate(binding(kVK_ANSI_S, option, "S"), for: "capture", defaults: suite), .blocksTyping)
        XCTAssertEqual(ShortcutStore.validate(binding(kVK_ANSI_A, control, "A"), for: "capture", defaults: suite), .blocksTyping)
        XCTAssertEqual(ShortcutStore.validate(binding(kVK_ANSI_S, option | UInt32(shiftKey), "S"), for: "capture", defaults: suite), .blocksTyping)
        XCTAssertNil(ShortcutStore.validate(binding(kVK_ANSI_S, control | option, "S"), for: "capture", defaults: suite))
    }

    func testCommandReturnIsRefusedBecauseChatAppsSendWithIt() {
        XCTAssertEqual(ShortcutStore.validate(binding(kVK_Return, command, "↩"), for: "answerNow", defaults: suite), .blocksTyping)
    }

    func testKeysMacOSOwnsAreRefused() {
        let mask = ShortcutBinding.optionCommandMask
        guard case .reservedBySystem = ShortcutStore.validate(binding(kVK_ANSI_M, mask, "M"), for: "capture", defaults: suite) else {
            return XCTFail("⌥⌘M should be reserved")
        }
        guard case .reservedBySystem = ShortcutStore.validate(binding(kVK_Space, command, "Space"), for: "capture", defaults: suite) else {
            return XCTFail("⌘Space should be reserved")
        }
    }

    func testAKeyAnotherShortcutAlreadyUsesIsRefused() {
        // ⌥⌘S is "Read the screen".
        let error = ShortcutStore.validate(ShortcutCatalog.defaultBinding(for: "capture")!, for: "copy", defaults: suite)
        XCTAssertEqual(error, .taken(by: "Read the screen"))
        // So is the show/hide key (⌥Space by default).
        let toggle = ToggleHotkeyBinding.current
        let sameAsToggle = ShortcutBinding(keyCode: toggle.keyCode, carbonModifiers: toggle.carbonModifiers, keyLabel: "Space")
        XCTAssertEqual(ShortcutStore.validate(sameAsToggle, for: "copy", defaults: suite), .taken(by: "Show or hide the overlay"))
    }

    func testARefusedKeyIsNotSaved() {
        _ = ShortcutStore.set(binding(kVK_ANSI_S, 0, "S"), for: "capture", defaults: suite)
        XCTAssertFalse(ShortcutStore.isCustomized("capture", defaults: suite))
    }

    func testKeyCapsFollowTheMacOSModifierOrder() {
        let all = binding(kVK_ANSI_K, control | option | UInt32(shiftKey) | command, "K")
        XCTAssertEqual(all.keys, ["⌃", "⌥", "⇧", "⌘", "K"])
    }
}
