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

/// Renders live SSE-streamed AI text with a blinking cursor.
///
/// Design principles:
///   - NO artificial word throttle — SSE already delivers word-by-word at natural pace
///   - Text renders immediately as each chunk arrives (16ms flush from ResponseManager)
///   - Cursor is isolated in its own view so text updates don't interrupt the blink cycle
///   - Markdown is sanitized on every update for correct mid-stream bold/italic rendering
///   - On `isStreaming = false`, crossfades to FormattedResponseText (full markdown)
@MainActor
struct StreamingTextView: View {
    let text: String
    let isStreaming: Bool
    var fontSize: CGFloat = 13
    var weight: Font.Weight = .regular

    var body: some View {
        if isStreaming {
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                // Text renders immediately — no animation modifier that re-fires per token
                streamingMarkdownText
                    .font(.system(size: fontSize, weight: .medium, design: .default))
                    .foregroundStyle(.primary.opacity(0.95))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                // Isolated cursor view — not affected by text updates
                BlinkingCursor(fontSize: fontSize)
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

// MARK: - BlinkingCursor

/// Isolated cursor view whose blink cycle is never interrupted by parent text updates.
///
/// By being a separate struct with its own identity, SwiftUI never re-creates this
/// view when `text` changes in StreamingTextView — the blink animation runs continuously
/// for the lifetime of the streaming session.
private struct BlinkingCursor: View {
    let fontSize: CGFloat
    @State private var visible = true

    var body: some View {
        Text("\u{258C}")   // ▌ LEFT HALF BLOCK — thinner than ▊, feels more cursor-like
            .font(.system(size: fontSize - 1, weight: .light))
            .foregroundStyle(Color.blue.opacity(visible ? 0.85 : 0.0))
            .onAppear {
                // Use withAnimation to start the blink loop — avoids the
                // repeatForever animation becoming unsynced on re-renders
                withAnimation(
                    .easeInOut(duration: 0.5)
                    .repeatForever(autoreverses: true)
                ) {
                    visible = false
                }
            }
    }
}

// MARK: - WordRevealController

/// Class-based controller for word-by-word streaming reveal.
///
/// CRITICAL RULES:
/// 1. Must be a class — Swift captures struct `self` by VALUE in Tasks, giving stale state.
///    A class gives a stable reference that always reflects current property values.
/// 2. When streaming ends, DO NOT cancel the reveal task and snap words.
///    Let the task run to completion. This is the only way to show smooth word-by-word
///    animation even when Gemini delivers the full response in one large TCP burst.
/// 3. The view parent must keep `streamingText` non-empty long enough for the reveal to
///    complete — handled by the 1500ms delay in ResponseManager.deliver().
@MainActor
final class WordRevealController: ObservableObject {
    @Published var visibleWordCount: Int = 0
    @Published var cursorVisible: Bool = true
    @Published var isRevealDone: Bool = false

    private var revealTask: Task<Void, Never>?
    private var cursorTask: Task<Void, Never>?
    private var targetWordCount: Int = 0
    private var generationDone: Bool = false

    /// 8ms per word ≈ 125 words/sec. Fast enough that a 100-word response takes ~800ms,
    /// slow enough to feel distinctly word-by-word rather than instant.
    private let nsPerWord: UInt64 = 8_000_000

    // MARK: Public API

    /// New text chunk arrived from SSE stream.
    func received(wordCount newTarget: Int) {
        guard newTarget > 0 else { return }
        if revealTask == nil || revealTask!.isCancelled {
            startReveal(to: newTarget)
        } else {
            // Task is running — update target. The running loop reads self.targetWordCount
            // on every iteration since this is a class (reference semantics, not a copy).
            targetWordCount = max(targetWordCount, newTarget)
        }
    }

    /// Called when isStreaming → false. DO NOT snap or cancel the reveal.
    /// Just mark streaming as done and stop the cursor. The reveal continues.
    func streamingEnded(totalWords: Int) {
        generationDone = true
        // Ensure all received words are in the target
        targetWordCount = max(targetWordCount, totalWords)
        // Stop cursor — generation is complete
        cursorTask?.cancel()
        cursorTask = nil
        cursorVisible = false
        // If reveal task already finished before streaming ended, mark done now
        if revealTask == nil || revealTask!.isCancelled {
            if visibleWordCount >= targetWordCount {
                isRevealDone = true
            } else {
                // Edge case: task finished but more words were added after — restart
                startReveal(to: targetWordCount)
            }
        }
        // Otherwise: task is running, it will set isRevealDone when it finishes
    }

    func reset(wordCount initial: Int, animate: Bool) {
        teardown()
        generationDone = false
        isRevealDone = false
        cursorVisible = true
        targetWordCount = initial
        if animate {
            visibleWordCount = 0
            if initial > 0 { startReveal(to: initial) }
        } else {
            visibleWordCount = initial
            isRevealDone = true
        }
        startCursorBlink()
    }

    func teardown() {
        revealTask?.cancel()
        cursorTask?.cancel()
        revealTask = nil
        cursorTask = nil
    }

    // MARK: Private

    private func startReveal(to target: Int) {
        targetWordCount = max(targetWordCount, target)
        revealTask = Task { [weak self] in
            guard let self else { return }
            while self.visibleWordCount < self.targetWordCount {
                guard !Task.isCancelled else { return }
                self.visibleWordCount += 1
                try? await Task.sleep(nanoseconds: self.nsPerWord)
            }
            self.revealTask = nil
            // Mark done only after reveal completes AND generation has ended
            if self.generationDone {
                self.isRevealDone = true
            }
        }
    }

    private func startCursorBlink() {
        cursorTask?.cancel()
        cursorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled else { break }
                self.cursorVisible.toggle()
            }
        }
    }
}

// MARK: - StreamingWordRevealText

/// ChatGPT-style word-by-word streaming reveal backed by WordRevealController.
///
/// Root cause this solves:
///   Gemini Flash delivers tokens in 1-2 large TCP bursts (not one-per-word).
///   Without client throttling, the UI renders: "3 words" → (16ms) → "all 80 words".
///   This view buffers all received words in `targetWordCount` and reveals them at
///   8ms/word regardless of how fast the underlying stream delivers them.
///
/// Key behavior:
///   - When isStreaming → false, the reveal task CONTINUES running (no snap).
///   - The cursor disappears when generation ends, but words keep appearing.
///   - After all words are revealed, crossfades to FormattedResponseText.
///   - ResponseManager.deliver() uses a 1500ms delay before clearing streamingText,
///     giving this view time to finish the reveal before it disappears.
@MainActor
struct StreamingWordRevealText: View {
    let text: String
    let isStreaming: Bool
    var fontSize: CGFloat = 13

    @StateObject private var controller = WordRevealController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if !controller.isRevealDone {
                streamingBody
            } else {
                FormattedResponseText(text: text, fontSize: fontSize, weight: .medium)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.isRevealDone)
        .onChange(of: text) { oldText, newText in
            if reduceMotion {
                controller.visibleWordCount = wordCount(newText)
            } else {
                // If the stream recovered/retried, the new text won't be an append of the old text.
                // Reset the reveal to 0 so we don't instantly pop in the first N words of the new response.
                if !oldText.isEmpty, !newText.hasPrefix(oldText.prefix(min(10, oldText.count))) {
                    controller.reset(wordCount: wordCount(newText), animate: true)
                } else {
                    controller.received(wordCount: wordCount(newText))
                }
            }
        }
        .onChange(of: isStreaming) { _, nowStreaming in
            // KEY FIX: when streaming ends, DO NOT snap or cancel the reveal.
            // streamingEnded() only stops the cursor and marks generationDone.
            // The reveal task keeps running at 8ms/word until all words appear.
            if !nowStreaming {
                controller.streamingEnded(totalWords: totalWords)
            }
        }
        .onAppear {
            let count = wordCount(text)
            guard !reduceMotion else {
                controller.reset(wordCount: count, animate: false)
                return
            }
            // ALWAYS animate, even when isStreaming is already false.
            //
            // Root cause: ResponseManager sets streamingText = fullText and
            // isGenerating = false in the same synchronous MainActor task slice
            // (no await between them). SwiftUI batches both @Published mutations
            // into ONE render, so StreamingWordRevealText's very first appearance
            // already has isStreaming = false. The old `!isStreaming → animate: false`
            // path caused immediate full-text display with zero word animation.
            //
            // onChange(of: isStreaming) also never fires in this scenario because
            // the value was never `true` during this view's lifetime.
            controller.reset(wordCount: count, animate: count > 0)
            if !isStreaming {
                // Streaming already ended — stop cursor, mark generationDone.
                // The reveal task from reset() will run to completion and set
                // isRevealDone = true when finished.
                controller.streamingEnded(totalWords: count)
            }
        }
        .onDisappear {
            controller.teardown()
        }
    }

    @ViewBuilder
    private var streamingBody: some View {
        let words = splitWords(text)
        let visible = Array(words.prefix(controller.visibleWordCount))
        let joined = visible.joined(separator: " ")
        let sanitized = StreamingTextView.sanitizeStreamingMarkdown(joined)

        HStack(alignment: .lastTextBaseline, spacing: 0) {
            Group {
                if let attributed = try? AttributedString(markdown: sanitized) {
                    Text(attributed)
                } else {
                    Text(joined)
                }
            }
            .font(.system(size: fontSize, weight: .medium, design: .default))
            .foregroundStyle(.primary.opacity(0.95))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)

            // Cursor fades out when streaming ends; disappears when reveal is done
            if !controller.isRevealDone {
                Text("\u{258C}")   // ▌ LEFT HALF BLOCK
                    .font(.system(size: fontSize - 1, weight: .light))
                    .foregroundStyle(Color.blue.opacity(controller.cursorVisible ? 0.85 : 0.0))
                    .animation(.easeInOut(duration: 0.4), value: controller.cursorVisible)
            }
        }
    }

    private var totalWords: Int { wordCount(text) }
    private func wordCount(_ s: String) -> Int { splitWords(s).count }
    private func splitWords(_ s: String) -> [String] {
        s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    }
}

// MARK: - Previews

#Preview("TypewriterText") {
    TypewriterText(
        fullText: "Tell me about a time when you had to lead a team through a difficult project. I would approach this by first setting clear expectations..."
    )
    .padding()
    .frame(width: 400)
}

#Preview("StreamingWordRevealText — Live") {
    VStack(alignment: .leading, spacing: 20) {
        StreamingWordRevealText(
            text: "Absolutely, that's a critical quality. I've found that approaching challenges with a 'we can figure this out' mindset, and then proactively owning the solution even when it's tough, is how you really make an impact and build confidence with the team.",
            isStreaming: true,
            fontSize: 13
        )
        .padding()
        .frame(width: 440)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

        StreamingWordRevealText(
            text: "This is a completed response shown without the cursor.",
            isStreaming: false,
            fontSize: 13
        )
        .padding()
        .frame(width: 440)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    .padding()
}
