import SwiftUI

/// What a key press does in the capture panel.
enum CapturePanelAction: Equatable {
    case scroll(by: Int)
    /// -1 is the earlier capture, +1 the later one.
    case showHistory(by: Int)
    case cycleTab
    /// The 1-based number of the follow-up that was typed.
    case followUp(Int)
    case toggleTypingMode
    case regenerateSolution
    /// Run the solution's examples again.
    case runExamples
    case copyFocusedText
    /// Stops what is streaming, or, when nothing is, closes the panel.
    case escape
}

/// Keys the panel answers to once it has the keyboard (⌥⌘T, or a click).
///
/// Kept as data so the hint row and the key handler cannot disagree.
enum CapturePanelKeys {
    static let hint = "1–6 ask · J/K scroll · T tab · L type · C copy · E run · R redo · ←/→ history · Esc close"

    /// Keys that are not letters, whatever else is held down with them.
    private static let keyActions: [KeyEquivalent: CapturePanelAction] = [
        .downArrow: .scroll(by: 1),
        .upArrow: .scroll(by: -1),
        .leftArrow: .showHistory(by: -1),
        .rightArrow: .showHistory(by: 1),
        .tab: .cycleTab,
        .escape: .escape,
    ]

    /// Letters and brackets, by the lowercase character that was typed.
    private static let characterActions: [String: CapturePanelAction] = [
        "j": .scroll(by: 1),
        "k": .scroll(by: -1),
        "t": .cycleTab,
        "l": .toggleTypingMode,
        "r": .regenerateSolution,
        "e": .runExamples,
        "[": .showHistory(by: -1),
        "]": .showHistory(by: 1),
        "c": .copyFocusedText,
    ]

    private static let followUpNumbers = 1...6

    /// What a key press means, or `nil` to leave it alone. A letter only counts
    /// with nothing held but Shift: with ⌘, ⌥ or ⌃ it belongs to the system and
    /// to the global hotkeys.
    static func action(for key: KeyEquivalent, characters: String, modifiers: EventModifiers) -> CapturePanelAction? {
        if let action = keyActions[key] { return action }
        guard modifiers.isEmpty || modifiers == .shift else { return nil }
        return followUp(for: characters) ?? characterActions[characters.lowercased()]
    }

    private static func followUp(for characters: String) -> CapturePanelAction? {
        guard characters.count == 1, let number = Int(characters), followUpNumbers.contains(number) else { return nil }
        return .followUp(number)
    }
}

extension ScreenCaptureViewModel {
    /// The panel's keys that act on the capture alone. Closing the panel and
    /// copying need the panel itself, so it does those.
    func perform(_ action: CapturePanelAction) {
        switch action {
        case .scroll(let step): scroll(by: step)
        case .showHistory(let step): showCapture(by: step)
        case .cycleTab: cycleTab()
        case .followUp(let position): runFollowUp(at: position)
        case .toggleTypingMode: toggleTypingMode()
        case .regenerateSolution: regenerateSolution()
        case .runExamples: rerunExamples()
        case .copyFocusedText, .escape: break
        }
    }

    private func showCapture(by step: Int) {
        if step < 0 { showPreviousCapture() } else { showNextCapture() }
    }
}
