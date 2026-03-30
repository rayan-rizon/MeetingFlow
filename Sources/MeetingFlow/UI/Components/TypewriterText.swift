import SwiftUI

// MARK: - TypewriterText

/// Reveals text character-by-character with a blinking cursor.
/// Optimized for streaming AI responses — new characters are appended
/// without restarting the animation.
@MainActor
struct TypewriterText: View {

    let fullText: String
    var fontSize: CGFloat = 13
    var weight: Font.Weight = .regular
    var speed: Double = 0.02       // seconds per character
    var cursorColor: Color = .accentColor

    @State private var visibleCount: Int = 0
    @State private var showCursor: Bool = true
    @State private var cursorTimer: Timer?
    @State private var animationTask: Task<Void, Never>?

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Text(.init(String(fullText.prefix(visibleCount))))
                .font(.system(size: fontSize, weight: weight, design: .rounded))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            // Blinking cursor
            if visibleCount < fullText.count || showCursor {
                RoundedRectangle(cornerRadius: 1)
                    .fill(cursorColor)
                    .frame(width: 2, height: fontSize * 1.1)
                    .opacity(showCursor ? 1 : 0)
                    .animation(.easeInOut(duration: 0.4), value: showCursor)
                    .padding(.leading, 1)
            }
        }
        .onChange(of: fullText) { _, _ in
            animateNewCharacters()
        }
        .onAppear {
            visibleCount = 0
            animateNewCharacters()
            startCursorBlink()
        }
        .onDisappear {
            cursorTimer?.invalidate()
            animationTask?.cancel()
        }
    }

    private func animateNewCharacters() {
        let targetCount = fullText.count
        guard visibleCount < targetCount else { return }

        animationTask?.cancel()
        
        animationTask = Task { @MainActor in
            while visibleCount < fullText.count {
                guard !Task.isCancelled else { break }
                visibleCount += 1
                try? await Task.sleep(nanoseconds: UInt64(speed * 1_000_000_000))
            }
        }
    }

    private func startCursorBlink() {
        cursorTimer?.invalidate()
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            Task { @MainActor in
                showCursor.toggle()
            }
        }
    }
}

// MARK: - WordByWordText

/// Reveals text word-by-word with incremental animation.
/// When `fullText` changes and the new text is an extension of the old text,
/// only the NEW words are animated — existing words remain visible instantly.
/// This prevents the "restart from scratch" flicker during live transcription updates.
@MainActor
struct WordByWordText: View {
    let fullText: String
    var fontSize: CGFloat = 13
    var weight: Font.Weight = .regular
    var speed: Double = 0.04 // seconds per word (faster for live feel)
    var multilineAlignment: TextAlignment = .leading

    @State private var visibleWordCount: Int = 0
    @State private var animationTask: Task<Void, Never>?
    @State private var previousWordCount: Int = 0

    var body: some View {
        let words = getWords(from: fullText)
        let displayWords = Array(words.prefix(visibleWordCount))
        
        Text(displayWords.joined(separator: " "))
            .font(.system(size: fontSize, weight: weight, design: .rounded))
            .textSelection(.enabled)
            .multilineTextAlignment(multilineAlignment)
            .onChange(of: fullText) { _, newText in
                let newWords = getWords(from: newText)
                
                if newWords.count < visibleWordCount {
                    // Text got shorter (e.g., correction) — snap to new count
                    visibleWordCount = newWords.count
                    previousWordCount = newWords.count
                } else if newWords.count > visibleWordCount {
                    // Text got longer — only animate the NEW words
                    // Keep existing words visible, animate from current position
                    animateNewWords(targetWordsCount: newWords.count)
                }
                // If same count, no action needed
            }
            .onAppear {
                let words = getWords(from: fullText)
                // On first appear, show all existing words instantly, then animate new ones
                visibleWordCount = 0
                previousWordCount = 0
                animateNewWords(targetWordsCount: words.count)
            }
            .onDisappear {
                animationTask?.cancel()
            }
    }
    
    private func getWords(from text: String) -> [String] {
        return text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    }

    private func animateNewWords(targetWordsCount: Int) {
        guard visibleWordCount < targetWordsCount else { return }

        animationTask?.cancel()
        
        animationTask = Task { @MainActor in
            while visibleWordCount < targetWordsCount {
                guard !Task.isCancelled else { break }
                visibleWordCount += 1
                try? await Task.sleep(nanoseconds: UInt64(speed * 1_000_000_000))
            }
            previousWordCount = visibleWordCount
        }
    }
}

// MARK: - InstantText

/// Displays text instantly without any animation — ideal for rapidly updating
/// live partial transcripts where animation would cause visual lag.
@MainActor
struct InstantText: View {
    let text: String
    var fontSize: CGFloat = 13
    var weight: Font.Weight = .medium
    var multilineAlignment: TextAlignment = .leading

    var body: some View {
        Text(text)
            .animation(nil, value: text)
            .font(.system(size: fontSize, weight: weight, design: .rounded))
            .textSelection(.enabled)
            .multilineTextAlignment(multilineAlignment)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Streaming Text View

/// A wrapper for streaming AI text that handles both typewriter and instant modes.
/// During streaming, markdown is sanitized (unclosed markers are closed) so bold/italic
/// render correctly even before the full response arrives.
@MainActor
struct StreamingTextView: View {
    let text: String
    let isStreaming: Bool
    var fontSize: CGFloat = 13
    var weight: Font.Weight = .regular

    @State private var cursorVisible = true

    var body: some View {
        if isStreaming {
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                streamingMarkdownText
                    .font(.system(size: fontSize, weight: .medium, design: .default))
                    .foregroundStyle(.primary.opacity(0.95))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(.easeOut(duration: 0.1), value: text)

                Text("▊")
                    .font(.system(size: fontSize - 1, weight: .medium))
                    .foregroundStyle(Color.blue.opacity(cursorVisible ? 0.6 : 0.0))
                    .animation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true), value: cursorVisible)
                    .onAppear { cursorVisible.toggle() }
            }
            .transition(.opacity)
        } else {
            FormattedResponseText(text: text, fontSize: fontSize, weight: .medium)
                .transition(.opacity)
        }
    }

    /// Renders streaming text with markdown, sanitizing unclosed markers.
    private var streamingMarkdownText: Text {
        let sanitized = Self.sanitizeStreamingMarkdown(text)
        if let attributed = try? AttributedString(markdown: sanitized) {
            return Text(attributed)
        }
        return Text(text)
    }

    /// Closes unclosed markdown bold/italic markers so partial text renders correctly.
    static func sanitizeStreamingMarkdown(_ text: String) -> String {
        var result = text

        // Count occurrences of ** (bold markers)
        let boldCount = result.components(separatedBy: "**").count - 1
        if boldCount % 2 != 0 {
            // Odd number of ** means one is unclosed — close it
            result += "**"
        }

        // Count standalone * (italic) — exclude ** which we already handled
        let withoutBold = result.replacingOccurrences(of: "**", with: "")
        let italicCount = withoutBold.filter({ $0 == "*" }).count
        if italicCount % 2 != 0 {
            result += "*"
        }

        return result
    }
}

#Preview {
    TypewriterText(
        fullText: "Tell me about a time when you had to lead a team through a difficult project. I would approach this by first setting clear expectations..."
    )
    .padding()
    .frame(width: 400)
}
