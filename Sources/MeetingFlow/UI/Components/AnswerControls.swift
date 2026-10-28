import SwiftUI

// MARK: - Answer Pager

/// "‹ 2 of 5 ›" in the answer header. Steps through earlier answers in the
/// answer's own slot, so going back never means hunting through cards.
struct AnswerPager: View {
    let position: Int
    let count: Int
    let isBrowsing: Bool
    let onStep: (Int) -> Void
    let onLatest: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            if isBrowsing {
                Button(action: onLatest) {
                    Text("Latest")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.statusInfo)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.statusInfo.opacity(0.14)))
                }
                .buttonStyle(.overlayPress)
                .help("Back to the latest answer")
                .accessibilityLabel("Back to the latest answer")
                .padding(.trailing, 4)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            stepButton("chevron.left", delta: -1, enabled: position > 1,
                       help: "Earlier answer (\(MeetingShortcut.olderAnswerLabel))")
            Text("\(position) of \(count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .frame(minWidth: 34)
                .accessibilityLabel("Answer \(position) of \(count)")
            stepButton("chevron.right", delta: 1, enabled: position < count,
                       help: "Newer answer (\(MeetingShortcut.newerAnswerLabel))")
        }
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: isBrowsing)
    }

    private func stepButton(_ icon: String, delta: Int, enabled: Bool, help: String) -> some View {
        Button { onStep(delta) } label: {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.overlayPress)
        .foregroundStyle(enabled ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.35))
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(delta < 0 ? "Earlier answer" : "Newer answer")
    }
}

// MARK: - Question Correction

/// Edits the question in place when the transcription misheard a word.
/// Return re-answers the corrected question; Escape puts it back.
struct QuestionCorrectionField: View {
    @Binding var draft: String
    let original: String
    /// Re-answer for the question behind the current answer; Save otherwise.
    var reanswers = true
    let onSubmit: () -> Void
    let onCancel: () -> Void

    @FocusState private var isFocused: Bool

    private var hasChange: Bool {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !clean.isEmpty && clean != original
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("What was actually said", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .lineLimit(1...4)
                .focused($isFocused)
                .onSubmit { if hasChange { onSubmit() } }
                .onExitCommand(perform: onCancel)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.statusInfo.opacity(isFocused ? 0.55 : 0.2), lineWidth: 1)
                )
                .accessibilityLabel("Corrected words")

            HStack(spacing: 8) {
                Text(reanswers ? "Fix the misheard words, then re-answer." : "Fix the misheard words.")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.overlayPress)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Button(action: onSubmit) {
                    HStack(spacing: 4) {
                        Image(systemName: reanswers ? "arrow.clockwise" : "checkmark")
                            .font(.system(size: 9, weight: .bold))
                        Text(reanswers ? "Re-answer" : "Save")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(hasChange ? Color.white : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(hasChange ? Color.statusInfo : Color.primary.opacity(0.08)))
                }
                .buttonStyle(.overlayPress)
                .disabled(!hasChange)
                .help(reanswers ? "Answer the corrected question (Return)" : "Save the corrected words (Return)")
            }
        }
        .onAppear { isFocused = true }
    }
}

// MARK: - Empty answer column

/// Before the first answer: what will happen, in the words of the current mode.
struct AnswerEmptyState: View {
    @AppStorage(ReplyMode.defaultsKey) private var modeRaw = ReplyMode.questions.rawValue

    var body: some View {
        let mode = ReplyMode(rawValue: modeRaw) ?? .questions
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: mode == .onRequest ? "hand.raised" : "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.statusInfo)
                Text(mode == .onRequest ? "Answers when you ask" : "Answers will appear here")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            Text(mode.detail)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Answer Composer

/// The one place to talk to the assistant during a meeting, pinned under the
/// answer: type a question or say what to change, answer the latest speech
/// now, or select an area of the screen to ask about.
///
/// It replaced two controls that did overlapping jobs in different corners:
/// an "Answer now" bar above the transcript and a faint steering field here.
struct AnswerComposer: View {
    @ObservedObject var responseManager: ResponseManager
    let isListening: Bool
    var focusOnAppear = false
    var onDismiss: () -> Void = {}

    @ObservedObject private var area = AreaCaptureService.shared
    @AppStorage(ReplyMode.defaultsKey) private var modeRaw = ReplyMode.questions.rawValue
    @State private var text = ""
    @State private var showsQuickSettings = false
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var mode: ReplyMode { ReplyMode(rawValue: modeRaw) ?? .questions }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var steers: Bool { responseManager.noteSteersCurrentAnswer }

    private var placeholder: String {
        if area.attachments.count > 1 { return "Ask about these screenshots, or just press Send" }
        if area.attachment != nil { return "Ask about this screenshot, or just press Send" }
        return steers ? "Ask anything, or tell AI what to change in this answer"
                      : "Ask anything about the meeting or your screen"
    }

    private var canSend: Bool {
        responseManager.canSendNote && (area.attachment != nil || !trimmed.isEmpty)
    }

    /// Answer now leads when nothing is answered on its own, or the last
    /// speech was just skipped.
    private var answerNowIsPrimary: Bool {
        mode == .onRequest || responseManager.skippedReplyNotice != nil
    }

    private func send() {
        guard canSend else { return }
        area.sendComposed(trimmed)
        text = ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let notice = responseManager.skippedReplyNotice {
                statusLine(icon: "info.circle", text: notice, color: .secondary)
            }
            if let error = area.errorMessage {
                statusLine(icon: "exclamationmark.triangle", text: error, color: .statusWarning)
            }
            if !area.attachments.isEmpty {
                attachmentStrip
            }

            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .lineLimit(1...4)
                .focused($isFocused)
                .onSubmit(send)
                .onExitCommand {
                    text = ""
                    isFocused = false
                    onDismiss()
                }
                .accessibilityLabel("Ask AI, or tell it what to change in the answer")

            HStack(spacing: 6) {
                actionPill(
                    title: "Answer now", icon: "quote.bubble", hint: isListening ? MeetingShortcut.answerNowLabel : nil,
                    isPrimary: answerNowIsPrimary, isEnabled: responseManager.canAnswerLatestSpeech,
                    help: responseManager.canAnswerLatestSpeech
                        ? "Answer what the other person last said. Uses AI credits."
                        : "Available once the other person says something new.",
                    action: responseManager.answerLatestSpeech
                )
                actionPill(
                    title: area.isSelecting ? "Capturing…" : "Add screenshot", icon: "camera.viewfinder",
                    hint: MeetingShortcut.selectAreaLabel,
                    isPrimary: false, isEnabled: !area.isSelecting && area.canAddAttachment,
                    help: "Drag an area, click a window, or press F for the whole screen. It waits here for your question.",
                    action: area.selectArea
                )
                Spacer(minLength: 4)
                Button { showsQuickSettings.toggle() } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(showsQuickSettings ? Color.statusInfo : .secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(showsQuickSettings ? 0.1 : 0.05)))
                }
                .buttonStyle(.overlayPress)
                .help("Quick settings")
                .accessibilityLabel("Quick settings")
                .popover(isPresented: $showsQuickSettings, arrowEdge: .bottom) {
                    QuickSettingsPanel()
                        .followsStealthMode()
                }
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(canSend ? Color.white : Color.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(canSend ? Color.statusInfo : Color.primary.opacity(0.08)))
                }
                .buttonStyle(.overlayPress)
                .disabled(!canSend)
                .help("Send (Return)")
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        // A field you type into should read as one: a visible surface and a
        // tinted outline, not a faint strip at the bottom of the card.
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.statusInfo.opacity(isFocused ? 0.11 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.statusInfo.opacity(isFocused ? 0.7 : 0.32), lineWidth: 1)
        )
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: isFocused)
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: area.attachments)
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: responseManager.skippedReplyNotice)
        .onReceive(NotificationCenter.default.publisher(for: .answerNoteFocusRequested)) { _ in
            isFocused = true
        }
        // Hiding the transcript removes the composer; a quick-settings popover
        // left open stayed on screen pointing at nothing.
        .onReceive(OverlayPresentationState.shared.$isTranscriptVisible) { visible in
            if !visible { showsQuickSettings = false }
        }
        .onDisappear { showsQuickSettings = false }
        .onAppear { if focusOnAppear { isFocused = true } }
        .onChange(of: isFocused) { _, focused in
            if !focused && text.isEmpty && area.attachments.isEmpty { onDismiss() }
        }
        // A fresh area capture means the user is about to ask about it.
        .onChange(of: area.attachments.count) { old, new in
            if new > old { isFocused = true }
        }
    }

    private func statusLine(icon: String, text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
        .transition(.opacity)
    }

    /// The screenshots that go with the next question: small thumbnails,
    /// each removable, and a + tile to add another (up to four).
    private var attachmentStrip: some View {
        HStack(alignment: .center, spacing: 8) {
            ForEach(Array(area.attachments.enumerated()), id: \.element.id) { index, attachment in
                Image(nsImage: attachment.thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 58, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.6))
                    .overlay(alignment: .bottomLeading) {
                        if area.attachments.count > 1 {
                            Text("\(index + 1)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(width: 15, height: 15)
                                .background(Circle().fill(Color.brandOrange))
                                .padding(3)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        Button { area.remove(attachment.id) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .heavy))
                                .foregroundStyle(.white)
                                .frame(width: 16, height: 16)
                                .background(Circle().fill(Color.black.opacity(0.65)))
                        }
                        .buttonStyle(.overlayPress)
                        .offset(x: 5, y: -5)
                        .help("Remove this screenshot")
                        .accessibilityLabel("Remove screenshot \(index + 1)")
                    }
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if area.canAddAttachment {
                Button(action: area.selectArea) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.overlayPress)
                .disabled(area.isSelecting)
                .help("Add another screenshot (\(MeetingShortcut.selectAreaLabel))")
                .accessibilityLabel("Add another screenshot")
            }
            Text(area.attachments.count == 1 ? "1 screenshot" : "\(area.attachments.count) screenshots")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
            Spacer(minLength: 0)
            // Read the stack as one screen in the capture panel, instead of
            // asking a question about it here. A long problem scrolled in
            // pieces is read as one problem.
            Button { ScreenCaptureViewModel.shared.analyzeStack() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.viewfinder")
                    Text("Read as one")
                    if isListening {
                        Text(MeetingShortcut.answerNowLabel).opacity(0.7)
                    }
                }
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.statusInfo)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Capsule().fill(Color.statusInfo.opacity(0.12)))
            }
            .buttonStyle(.overlayPress)
            .disabled(!trimmed.isEmpty)
            .help(trimmed.isEmpty
                  ? "Read the screenshots together in the capture panel. Uses AI credits."
                  : "You've typed a question — press Return to ask it about these screenshots.")
        }
        .padding(.top, 4)
        .transition(.opacity)
    }

    private func actionPill(title: String, icon: String, hint: String?, isPrimary: Bool, isEnabled: Bool,
                            help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                if let hint {
                    Text(hint)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .opacity(0.7)
                }
            }
            .foregroundStyle(isPrimary ? Color.white : Color.primary.opacity(0.85))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(isPrimary ? Color.statusInfo : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(isPrimary ? 0 : 0.1), lineWidth: 0.5))
        }
        .buttonStyle(.overlayPress)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .help(help)
        .accessibilityLabel(title)
    }
}

/// A quiet keyboard-shortcut label ("⌥⌘N").
struct KeyHint: View {
    let label: String
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary.opacity(0.8))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
            )
            .accessibilityHidden(true)
    }
}
