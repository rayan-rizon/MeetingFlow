import Combine
import SwiftUI
import XCTest
@testable import MeetingFlow

/// Which key does what in the capture panel once it has the keyboard.
///
/// The handler used to decide and act in one 34-line function that needed a real
/// key press, so none of it could be checked. The decision is now a plain lookup.
final class CapturePanelKeysTests: XCTestCase {

    private func action(_ key: KeyEquivalent, _ characters: String = "", _ modifiers: EventModifiers = []) -> CapturePanelAction? {
        CapturePanelKeys.action(for: key, characters: characters, modifiers: modifiers)
    }

    // MARK: Keys that are not letters

    func testTheArrowKeysScrollAndPageThroughHistory() {
        XCTAssertEqual(action(.downArrow), .scroll(by: 1))
        XCTAssertEqual(action(.upArrow), .scroll(by: -1))
        XCTAssertEqual(action(.leftArrow), .showHistory(by: -1))
        XCTAssertEqual(action(.rightArrow), .showHistory(by: 1))
    }

    func testTabSwitchesTabAndEscapeStopsOrDismisses() {
        XCTAssertEqual(action(.tab), .cycleTab)
        XCTAssertEqual(action(.escape), .escape)
    }

    func testModifiersDoNotChangeWhatAnArrowTabOrEscapeDo() {
        for modifiers: EventModifiers in [.command, .option, .shift, [.command, .shift]] {
            XCTAssertEqual(action(.downArrow, "", modifiers), .scroll(by: 1))
            XCTAssertEqual(action(.tab, "", modifiers), .cycleTab)
            XCTAssertEqual(action(.escape, "", modifiers), .escape)
        }
    }

    // MARK: Letters

    func testTheLetterKeys() {
        let expected: [(String, CapturePanelAction)] = [
            ("j", .scroll(by: 1)), ("k", .scroll(by: -1)), ("t", .cycleTab), ("l", .toggleTypingMode),
            ("r", .regenerateSolution), ("e", .runExamples), ("[", .showHistory(by: -1)), ("]", .showHistory(by: 1)), ("c", .copyFocusedText),
        ]
        for (character, wanted) in expected {
            XCTAssertEqual(action(KeyEquivalent(Character(character)), character), wanted, character)
        }
    }

    func testShiftOnlyMakesALetterCapital() {
        XCTAssertEqual(action("j", "J", .shift), .scroll(by: 1))
        XCTAssertEqual(action("c", "C", .shift), .copyFocusedText)
    }

    /// Typing in another app with the panel focused must not fire commands, and
    /// ⌘C or ⌥T belong to the system and to the global hotkeys.
    func testALetterWithACommandOptionOrControlHeldIsLeftAlone() {
        for modifiers: EventModifiers in [.command, .option, .control, [.shift, .command]] {
            XCTAssertNil(action("c", "c", modifiers))
            XCTAssertNil(action("j", "j", modifiers))
            XCTAssertNil(action("1", "1", modifiers))
        }
    }

    func testAnyOtherKeyIsLeftAlone() {
        XCTAssertNil(action("x", "x"))
        XCTAssertNil(action("a", "a"))
        XCTAssertNil(action(.home))
        XCTAssertNil(action(.space, " "))
    }

    // MARK: Follow-ups

    func testTheNumbersOneToSixRunTheFollowUpWithThatNumber() {
        for number in 1...6 {
            XCTAssertEqual(action(KeyEquivalent(Character("\(number)")), "\(number)"), .followUp(number))
        }
    }

    func testOtherNumbersAreLeftAlone() {
        for characters in ["0", "7", "9", "12", "+1", "٣", ""] {
            XCTAssertNil(action("1", characters), "\(characters.debugDescription)")
        }
    }

    // MARK: The hint row

    /// The hint under the panel and the handler are meant to agree: every key
    /// the hint names must do something.
    func testEveryKeyTheHintNamesDoesSomething() {
        let hint = CapturePanelKeys.hint
        for named in ["1–6", "J/K", "T", "L", "C", "E", "R", "←/→", "Esc"] {
            XCTAssertTrue(hint.contains(named), "the hint no longer names \(named)")
        }
        for character in ["1", "2", "3", "4", "5", "6", "j", "k", "t", "l", "c", "e", "r"] {
            XCTAssertNotNil(action(KeyEquivalent(Character(character)), character), "the hint names \(character) but it does nothing")
        }
        XCTAssertNotNil(action(.leftArrow))
        XCTAssertNotNil(action(.rightArrow))
        XCTAssertNotNil(action(.escape))
    }
}

/// What the actions do to the capture itself. Dismissing and copying need the
/// panel, so they are left to it.
@MainActor
final class CapturePanelActionTests: XCTestCase {

    private var vm: ScreenCaptureViewModel { .shared }

    override func setUp() async throws {
        vm.panelHasKeyboard = false
    }

    override func tearDown() async throws {
        vm.panelHasKeyboard = false
        vm.dismiss()
    }

    func testPagingBackAndForwardThroughHistory() {
        vm.debugSeedSample(kind: "chart", typing: false, withNote: false)
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)

        vm.perform(.showHistory(by: -1))
        XCTAssertEqual(vm.screenAnalysis?.kind, .chart)

        vm.perform(.showHistory(by: 1))
        XCTAssertEqual(vm.screenAnalysis?.kind, .code)
    }

    func testTypingModeOpensOnTheSolutionAndTogglesOff() {
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)

        vm.perform(.toggleTypingMode)
        XCTAssertTrue(vm.isTypingMode)
        XCTAssertEqual(vm.selectedTab, .solution)

        vm.perform(.toggleTypingMode)
        XCTAssertFalse(vm.isTypingMode)
    }

    func testTypingModeNeedsASolution() {
        vm.debugSeedSample(kind: "chart", typing: false, withNote: false)

        vm.perform(.toggleTypingMode)

        XCTAssertFalse(vm.isTypingMode, "a chart has no code to type")
    }

    func testScrollingAsksTheViewToScrollAndStepsTheTypedLineInTypingMode() {
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)
        var requested: [Int] = []
        let subscription = vm.scrollRequests.sink { requested.append($0) }
        defer { subscription.cancel() }

        vm.perform(.scroll(by: 1))
        XCTAssertEqual(requested, [1])
        XCTAssertEqual(vm.typingLine, 0, "outside typing mode the line does not move")

        vm.perform(.toggleTypingMode)
        vm.perform(.scroll(by: 1))
        XCTAssertEqual(vm.typingLine, 1)
        vm.perform(.scroll(by: -1))
        vm.perform(.scroll(by: -1))
        XCTAssertEqual(vm.typingLine, 0, "it stops at the first line")
    }

    func testTheFirstTabPressGivesThePanelTheKeyboardAndLaterOnesSwitchTab() {
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)
        XCTAssertEqual(vm.selectedTab, .solution)
        let focusBefore = vm.focusRequest

        vm.perform(.cycleTab)
        XCTAssertEqual(vm.focusRequest, focusBefore + 1)
        XCTAssertEqual(vm.selectedTab, .solution, "the first press only asks for the keyboard")

        vm.panelHasKeyboard = true
        vm.perform(.cycleTab)
        XCTAssertEqual(vm.selectedTab, .screen)
    }

    func testAFollowUpNumberWithNothingBehindItDoesNothing() {
        vm.debugSeedSample(kind: "chart", typing: false, withNote: false)
        let before = vm.followUpActions

        vm.perform(.followUp(99))

        XCTAssertEqual(vm.followUpActions, before)
        XCTAssertFalse(vm.isBusyOnCurrent)
    }

    func testDismissingAndCopyingAreLeftToThePanel() {
        vm.debugSeedSample(kind: "code", typing: false, withNote: false)
        let tab = vm.selectedTab
        let records = vm.records.count

        vm.perform(.escape)
        vm.perform(.copyFocusedText)

        XCTAssertEqual(vm.selectedTab, tab)
        XCTAssertEqual(vm.records.count, records)
        XCTAssertNotNil(vm.solution, "nothing was dismissed")
    }
}
