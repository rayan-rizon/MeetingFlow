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
            XCTAssertEqual(entry.keys.isEmpty, entry.id == "startStop", entry.id)
        }
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "duplicate catalog id")
    }

    func testEveryRebindableShortcutHasAHandlerID() {
        let rebindable = ShortcutCatalog.all(defaults: suite).filter(\.isRebindable)
        XCTAssertFalse(rebindable.isEmpty)
        let ids = rebindable.compactMap(\.hotKeyID)
        XCTAssertEqual(ids.count, rebindable.count, "a rebindable shortcut has no hotkey id")
        XCTAssertEqual(Set(ids).count, ids.count, "two shortcuts share a hotkey id")
    }

    func testStartStopHasNoDefaultButCanBeAssignedAndCleared() throws {
        func startStop() throws -> ShortcutEntry {
            try XCTUnwrap(ShortcutCatalog.all(defaults: suite).first { $0.id == "startStop" })
        }

        XCTAssertNil(ShortcutCatalog.defaultBinding(for: "startStop"))
        XCTAssertTrue(try startStop().registrations.isEmpty)
        let key = ShortcutBinding.optionCommand(UInt32(kVK_ANSI_G), "G")
        XCTAssertNil(ShortcutStore.set(key, for: "startStop", defaults: suite))
        XCTAssertEqual(try startStop().registrations.map(\.chord), [key.chord])
        ShortcutStore.reset("startStop", defaults: suite)
        XCTAssertTrue(try startStop().registrations.isEmpty)
    }

    func testTheMeetingBasicsHaveTheirDefaultKeys() {
        let all = ShortcutCatalog.all(defaults: suite)
        func label(_ id: String) -> String? { all.first { $0.id == id }?.label }
        XCTAssertEqual(label("cheatSheet"), "⌥⌘/")
        XCTAssertEqual(label("copy"), "⌥⌘C")
        XCTAssertEqual(label("glance"), "⌥⌘B")
        XCTAssertEqual(label("pause"), "⌥⌘L")
        XCTAssertEqual(label("answerNow"), "⌥↩")
        XCTAssertEqual(label("selectArea"), "⌥⇥")
        XCTAssertEqual(label("capture"), "⌘K")
        XCTAssertEqual(label("note"), "⌘J")
        XCTAssertEqual(all.first { $0.id == "startStop" }?.scope, .anytime)
        XCTAssertEqual(all.first { $0.id == "note" }?.scope, .meeting)
        // Earlier/newer answer: ⌥← →, held like scrolling (meeting only), and
        // shown as a keycap beside the pager arrows.
        XCTAssertEqual(label("browse"), "⌥← →")
        XCTAssertEqual(all.first { $0.id == "browse" }?.scope, .meeting)
    }

    func testKeysOtherAppsUseAreHeldOnlyWhileTheyHaveSomethingToDo() {
        let all = ShortcutCatalog.all(defaults: suite)
        func scope(_ id: String) -> ShortcutScope? { all.first { $0.id == id }?.scope }
        // ⌥⌘S is Save All in editors, ⌥⌘← → switch browser tabs.
        for id in ["capture", "recapture", "lastCapture", "clickThrough", "move"] {
            XCTAssertEqual(scope(id), .onScreen, id)
        }
        XCTAssertEqual(scope("scroll"), .meeting)
        XCTAssertEqual(scope("stopAnswer"), .answerWriting)
        XCTAssertEqual(all.first { $0.id == "scroll" }?.label, "⌥↓ ↑")
    }

    func testEscStopsTheAnswerAndCanBePutBackAfterARebind() {
        XCTAssertEqual(ShortcutCatalog.defaultBinding(for: "stopAnswer")?.label, "Esc")
        XCTAssertNil(ShortcutStore.set(binding(53, option, "Esc"), for: "stopAnswer", defaults: suite))
        XCTAssertEqual(ShortcutStore.binding(for: "stopAnswer", defaults: suite)?.label, "⌥Esc")
        // Bare Esc is refused for anything else, but is always its own default.
        XCTAssertEqual(ShortcutStore.set(binding(53, 0, "Esc"), for: "note", defaults: suite), .needsModifier)
        XCTAssertNil(ShortcutStore.set(binding(53, 0, "Esc"), for: "stopAnswer", defaults: suite))
        XCTAssertFalse(ShortcutStore.isCustomized("stopAnswer", defaults: suite))
    }

    func testKeyHintsShowForOptionCommandAlone() {
        XCTAssertTrue(ShortcutHintState.isHintChord([.maskCommand, .maskAlternate]))
        XCTAssertTrue(ShortcutHintState.isHintChord([.maskCommand, .maskAlternate, .maskNumericPad]))
        XCTAssertFalse(ShortcutHintState.isHintChord([.maskCommand]))
        XCTAssertFalse(ShortcutHintState.isHintChord([.maskCommand, .maskAlternate, .maskShift]))
        XCTAssertFalse(ShortcutHintState.isHintChord([.maskCommand, .maskAlternate, .maskControl]))
    }

    func testTheHintStripHasAShortWordForEveryKeyItShows() {
        for id in ["stopAnswer", "answerNow", "scroll", "refine", "note",
                   "startStop", "capture", "selectArea", "cheatSheet"] {
            XCTAssertNotNil(ShortcutHintStrip.shortTitle(id), id)
            XCTAssertTrue(ShortcutCatalog.all(defaults: suite).contains { $0.id == id }, id)
        }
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

    func testGlobalRegistrationRoutesEachCatalogChordOnce() {
        let entries = ShortcutCatalog.all(defaults: suite)
        let routes = entries.flatMap(\.registrations)
        XCTAssertEqual(routes.count, entries.flatMap(\.chords).count)
        XCTAssertEqual(Set(routes.map(\.id)).count, routes.count)
        XCTAssertEqual(entries.first { $0.id == "browse" }?.registrations.map(\.id), [33, 34])
        XCTAssertEqual(entries.first { $0.id == "refine" }?.registrations.map(\.id), [11, 12, 13, 14, 15])
        XCTAssertTrue(entries.first { $0.id == "panelAsk" }?.registrations.isEmpty == true)
    }

    func testLikelyConflictsFollowTheChordRatherThanTheAction() {
        XCTAssertNotNil(ShortcutCatalog.all(defaults: suite).first { $0.id == "toggle" }?.overlapNote)
        XCTAssertNotNil(ShortcutCatalog.all(defaults: suite).first { $0.id == "capture" }?.overlapNote)
        let other = binding(kVK_F8, 0, "F8")
        XCTAssertNil(ShortcutStore.set(other, for: "capture", defaults: suite))
        XCTAssertNil(ShortcutCatalog.all(defaults: suite).first { $0.id == "capture" }?.overlapNote)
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
        // The Screen shortcut already belongs to a different action.
        let error = ShortcutStore.validate(ShortcutCatalog.defaultBinding(for: "capture")!, for: "note", defaults: suite)
        XCTAssertEqual(error, .taken(by: "Read the screen"))
        // So is the show/hide key (⌥Space by default).
        let toggle = ToggleHotkeyBinding.current
        let sameAsToggle = ShortcutBinding(keyCode: toggle.keyCode, carbonModifiers: toggle.carbonModifiers, keyLabel: "Space")
        XCTAssertEqual(ShortcutStore.validate(sameAsToggle, for: "note", defaults: suite), .taken(by: "Show or hide the overlay"))
    }

    func testARefusedKeyIsNotSaved() {
        _ = ShortcutStore.set(binding(kVK_ANSI_S, 0, "S"), for: "capture", defaults: suite)
        XCTAssertFalse(ShortcutStore.isCustomized("capture", defaults: suite))
    }

    func testKeyCapsFollowTheMacOSModifierOrder() {
        let all = binding(kVK_ANSI_K, control | option | UInt32(shiftKey) | command, "K")
        XCTAssertEqual(all.keys, ["⌃", "⌥", "⇧", "⌘", "K"])
    }

    // MARK: Show / hide is a free key

    func testShowHideCanBeRecordedLikeAnyOtherShortcut() {
        let key = binding(kVK_ANSI_Y, control | option, "Y")
        XCTAssertNil(ShortcutStore.set(key, for: "toggle", defaults: suite))
        XCTAssertEqual(ShortcutStore.binding(for: "toggle", defaults: suite), key)
        XCTAssertEqual(ShortcutCatalog.all(defaults: suite).first { $0.id == "toggle" }?.keys, ["⌃", "⌥", "Y"])
        ShortcutStore.reset("toggle", defaults: suite)
        XCTAssertEqual(ShortcutStore.binding(for: "toggle", defaults: suite)?.label, "⌥Space")
    }

    func testAPresetPickedBeforeCarriesOverAsTheUsersOwnKey() {
        suite.set(ToggleHotkeyBinding.controlOptionM.rawValue, forKey: ToggleHotkeyBinding.defaultsKey)
        ShortcutStore.migrateLegacyToggle(defaults: suite)
        XCTAssertEqual(ShortcutStore.binding(for: "toggle", defaults: suite)?.label, "⌃⌥M")
        XCTAssertNil(suite.string(forKey: ToggleHotkeyBinding.defaultsKey), "the old setting is consumed")
    }

    func testTheDefaultPresetNeedsNoMigration() {
        suite.set(ToggleHotkeyBinding.optionSpace.rawValue, forKey: ToggleHotkeyBinding.defaultsKey)
        ShortcutStore.migrateLegacyToggle(defaults: suite)
        XCTAssertFalse(ShortcutStore.isCustomized("toggle", defaults: suite))
    }

    // MARK: Master switch

    func testShortcutsAreOnUntilTheUserTurnsThemOff() {
        XCTAssertTrue(ShortcutStore.isEnabled(defaults: suite))
        ShortcutStore.setEnabled(false, defaults: suite)
        XCTAssertFalse(ShortcutStore.isEnabled(defaults: suite))
        ShortcutStore.setEnabled(true, defaults: suite)
        XCTAssertTrue(ShortcutStore.isEnabled(defaults: suite))
    }

    // MARK: Your own shortcuts

    func testYouCanCreateAShortcutAndItAppearsInTheMeetingGroup() throws {
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "Shorter", prompt: "Make it shorter.", defaults: suite))
        let entry = try XCTUnwrap(ShortcutCatalog.all(defaults: suite).first { $0.id == made.id })
        XCTAssertTrue(entry.isCustom)
        XCTAssertEqual(entry.scope, .meeting)
        XCTAssertEqual(entry.title, "Shorter")
        XCTAssertFalse(entry.hasKey, "a new shortcut has no key until the user records one")
        XCTAssertFalse(entry.isRebindable, "there is no default to go back to")
    }

    func testAShortcutWithoutAKeyTakesNothingFromAnApp() throws {
        CustomShortcutStore.add(name: "Draft", prompt: "Say it simply.", defaults: suite)
        XCTAssertTrue(ShortcutCatalog.all(defaults: suite).filter(\.isCustom).allSatisfy { $0.chords.isEmpty })
    }

    func testAnUnnamedShortcutIsNamedFromItsPrompt() throws {
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "  ", prompt: "Add one concrete example I can say aloud", defaults: suite))
        XCTAssertEqual(made.name, "Add one concrete example")
    }

    func testAnEmptyPromptCannotBeSaved() {
        XCTAssertNil(CustomShortcutStore.add(name: "Empty", prompt: "   \n ", defaults: suite))
        XCTAssertTrue(CustomShortcutStore.all(defaults: suite).isEmpty)
    }

    func testThePromptIsClippedToWhatTheNotePathAccepts() throws {
        let long = String(repeating: "a", count: CustomShortcutStore.maxPromptLength + 50)
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "Long", prompt: long, defaults: suite))
        XCTAssertEqual(made.prompt.count, CustomShortcutStore.maxPromptLength)
    }

    func testThereIsAFixedLimitOnHowManyYouCanMake() {
        for index in 0..<CustomShortcutStore.maxCount {
            XCTAssertNotNil(CustomShortcutStore.add(name: "S\(index)", prompt: "Prompt \(index)", defaults: suite))
        }
        XCTAssertNil(CustomShortcutStore.add(name: "One more", prompt: "Too many", defaults: suite))
    }

    func testYouCanGiveItAKeyAndEditItAndDeleteIt() throws {
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "Shorter", prompt: "Make it shorter.", defaults: suite))
        let key = binding(kVK_ANSI_Q, ShortcutBinding.optionCommandMask, "Q")
        XCTAssertNil(CustomShortcutStore.setBinding(key, for: made.id, defaults: suite))
        XCTAssertEqual(CustomShortcutStore.shortcut(id: made.id, defaults: suite)?.binding, key)
        XCTAssertEqual(ShortcutCatalog.all(defaults: suite).first { $0.id == made.id }?.chords,
                       [ShortcutChord(keyCode: key.keyCode, modifiers: key.carbonModifiers)])

        XCTAssertTrue(CustomShortcutStore.update(id: made.id, name: "Brief", prompt: "Cut it in half.", defaults: suite))
        XCTAssertEqual(CustomShortcutStore.shortcut(id: made.id, defaults: suite)?.name, "Brief")
        XCTAssertEqual(CustomShortcutStore.shortcut(id: made.id, defaults: suite)?.binding, key, "editing keeps the key")

        CustomShortcutStore.delete(id: made.id, defaults: suite)
        XCTAssertNil(CustomShortcutStore.shortcut(id: made.id, defaults: suite))
        XCTAssertNil(ShortcutCatalog.all(defaults: suite).first { $0.id == made.id })
    }

    func testYourShortcutCannotTakeAKeyABuiltInUses() throws {
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "Mine", prompt: "Do it.", defaults: suite))
        // The Screen shortcut already belongs to a different action.
        let error = CustomShortcutStore.setBinding(ShortcutCatalog.defaultBinding(for: "capture")!, for: made.id, defaults: suite)
        XCTAssertEqual(error, .taken(by: "Read the screen"))
        XCTAssertNil(CustomShortcutStore.shortcut(id: made.id, defaults: suite)?.binding, "a refused key is not saved")
    }

    func testABuiltInCannotTakeTheKeyOfYourShortcut() throws {
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "Mine", prompt: "Do it.", defaults: suite))
        let key = binding(kVK_ANSI_Q, ShortcutBinding.optionCommandMask, "Q")
        XCTAssertNil(CustomShortcutStore.setBinding(key, for: made.id, defaults: suite))
        XCTAssertEqual(ShortcutStore.validate(key, for: "note", defaults: suite), .taken(by: "Mine"))
    }

    func testYourShortcutFollowsTheSameSafetyRulesAsTheBuiltIns() throws {
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "Mine", prompt: "Do it.", defaults: suite))
        XCTAssertEqual(CustomShortcutStore.setBinding(binding(kVK_ANSI_S, 0, "S"), for: made.id, defaults: suite), .needsModifier)
        XCTAssertEqual(CustomShortcutStore.setBinding(binding(kVK_ANSI_S, option, "S"), for: made.id, defaults: suite), .blocksTyping)
    }

    func testRestoreDefaultsLeavesYourShortcutsAlone() throws {
        let made = try XCTUnwrap(CustomShortcutStore.add(name: "Mine", prompt: "Do it.", defaults: suite))
        XCTAssertNil(ShortcutStore.set(binding(kVK_ANSI_Y, control | option, "Y"), for: "capture", defaults: suite))
        ShortcutStore.resetAll(defaults: suite)
        XCTAssertFalse(ShortcutStore.isCustomized("capture", defaults: suite))
        XCTAssertNotNil(CustomShortcutStore.shortcut(id: made.id, defaults: suite))
    }

    func testHotKeyIDsStayClearOfTheBuiltInsAndMapBackToAPosition() throws {
        let first = try XCTUnwrap(CustomShortcutStore.add(name: "A", prompt: "a", defaults: suite))
        let second = try XCTUnwrap(CustomShortcutStore.add(name: "B", prompt: "b", defaults: suite))
        let builtIn = Set(ShortcutCatalog.all(defaults: suite).filter { !$0.isCustom }.compactMap(\.hotKeyID))
        XCTAssertTrue(builtIn.allSatisfy { $0 < CustomShortcutStore.hotKeyBase })
        let secondID = try XCTUnwrap(CustomShortcutStore.hotKeyID(for: second.id, defaults: suite))
        XCTAssertEqual(CustomShortcutStore.slot(forHotKeyID: secondID), 1)
        XCTAssertEqual(CustomShortcutStore.hotKeyID(for: first.id, defaults: suite), CustomShortcutStore.hotKeyBase)
        XCTAssertNil(CustomShortcutStore.slot(forHotKeyID: 30))
        XCTAssertNil(CustomShortcutStore.slot(forHotKeyID: CustomShortcutStore.hotKeyBase + UInt32(CustomShortcutStore.maxCount)))
    }
}
