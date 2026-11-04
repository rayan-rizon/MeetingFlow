import SwiftUI

/// A multi-line text field that grows with its content.
///
/// A bare `TextEditor` has a fixed frame: paste a résumé into a 72pt box and
/// you scroll through four lines of it. This one starts at `minHeight`, grows
/// line by line as you type or paste, and stops at `maxHeight`, where it scrolls
/// internally. The Windows `GrowingTextBox` uses the same bounds (see
/// `SettingsWindow.xaml`) so both apps behave the same.
///
/// Height follows an invisible `Text` that wraps the same string at the same
/// font, so the box is always exactly as tall as its content. Growth is a short
/// ease-out (the box is responding to the user) and is skipped under Reduce
/// Motion.
struct GrowingFieldEditor: View {
    @Binding var text: String
    let placeholder: String
    var minHeight: CGFloat = 60
    var maxHeight: CGFloat = 240

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var contentHeight: CGFloat = 0
    @FocusState private var isFocused: Bool

    private static let font = Font.system(size: 13)
    private static let verticalInset: CGFloat = 6
    /// NSTextView keeps 5pt of line-fragment padding on each side of the text.
    private static let textPadding: CGFloat = 5

    private var height: CGFloat {
        min(max(contentHeight + Self.verticalInset * 2, minHeight), maxHeight)
    }

    var body: some View {
        TextEditor(text: $text)
            .font(Self.font)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 6)
            .padding(.vertical, Self.verticalInset)
            .frame(height: height)
            .focused($isFocused)
            .fieldChrome(RoundedRectangle(cornerRadius: 8, style: .continuous), isFocused: isFocused)
            .overlay(alignment: .topLeading) {
                // `TextEditor` has no prompt of its own. Hit-testing is disabled
                // so the placeholder never swallows the click that focuses the
                // editor underneath it.
                if text.isEmpty {
                    Text(placeholder)
                        .font(Self.font)
                        .foregroundStyle(.secondary.opacity(0.6))
                        .padding(.horizontal, 6 + Self.textPadding)
                        .padding(.vertical, Self.verticalInset + 1)
                        .allowsHitTesting(false)
                }
            }
            .background(alignment: .topLeading) { measurer }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: height)
    }

    /// Wraps the current text at the editor's width, invisibly, and reports the
    /// height it needs.
    private var measurer: some View {
        Text(text.isEmpty ? " " : text + (text.hasSuffix("\n") ? " " : ""))
            .font(Self.font)
            .padding(.horizontal, 6 + Self.textPadding)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: GrowingFieldHeightKey.self, value: proxy.size.height)
                }
            )
            .hidden()
            .accessibilityHidden(true)
            .onPreferenceChange(GrowingFieldHeightKey.self) { contentHeight = $0 }
    }
}

private struct GrowingFieldHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
