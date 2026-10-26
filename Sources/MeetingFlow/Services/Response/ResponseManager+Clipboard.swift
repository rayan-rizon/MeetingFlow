import AppKit

extension ResponseManager {
    /// The answer the Copy button and ⌥⌘C put on the pasteboard: what is
    /// streaming now, else the current answer, else the last finished one.
    var copyableAnswerText: String {
        if !streamingText.isEmpty { return streamingText }
        return currentResponse?.text ?? responseHistory.last?.text ?? ""
    }

    /// Copies the answer. Returns false when there is nothing to copy.
    @discardableResult
    func copyAnswerToPasteboard() -> Bool {
        let text = copyableAnswerText
        guard !text.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }
}
