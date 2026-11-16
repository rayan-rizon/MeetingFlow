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
    /// The keys that do the same, shown beside the arrows (meeting only: the
    /// shortcut exists only then).
    var showsShortcut = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            if showsShortcut {
                GlobalShortcutKeycap(id: "browse")
                    .padding(.trailing, 3)
                    .help("Earlier or newer answer (\(MeetingShortcut.browseLabel))")
            }
            if isBrowsing {
                Button(action: onLatest) {
                    Text("Latest")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(OverlayInk.primary(colorScheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.overlayPress)
                .help("Back to the latest answer")
                .accessibilityLabel("Back to the latest answer")
                .padding(.trailing, 4)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            stepButton("chevron.left", delta: -1, enabled: position > 1,
                       help: "Earlier answer")
            Text("\(position) of \(count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(OverlayInk.secondary(colorScheme))
                .contentTransition(.numericText())
                .frame(minWidth: 34)
                .accessibilityLabel("Answer \(position) of \(count)")
            stepButton("chevron.right", delta: 1, enabled: position < count,
                       help: "Newer answer")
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
        .foregroundStyle(enabled ? OverlayInk.secondary(colorScheme) : Color.secondary.opacity(0.35))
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
    @State private var isHovered = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// At rest the composer is one quiet line: the meeting rarely needs typing,
    /// so the screenshot and settings buttons appear only on hover, focus, or
    /// once something is being written.
    private var isAtRest: Bool {
        isListening && !isFocused && !isHovered && text.isEmpty && area.attachments.isEmpty
            && !showsQuickSettings && !area.isSelecting
    }

    private var mode: ReplyMode { ReplyMode(rawValue: modeRaw) ?? .questions }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var steers: Bool { responseManager.noteSteersCurrentAnswer }

    private var placeholder: String {
        if area.attachments.count > 1 { return "Ask about these screenshots, or just press Send" }
        if area.attachment != nil { return "Ask about this screenshot, or just press Send" }
        // One text in a meeting, whatever the pointer does: swapping it on
        // hover changed the words under the cursor every time it moved.
        if isListening { return steers ? "Ask, or steer this answer" : "Ask about the meeting or your screen" }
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

    private static let cornerRadius: CGFloat = 16
    /// The composer's own state changes (focus, typing, a notice): 200ms strong ease-out.
    private static let stateAnimation = OverlayMotion.surface(0.2)
    /// Hover grow / shrink: Apple's default UI spring (damping 1.0, response 0.4).
    private static let breathe: Animation = .spring(response: 0.4, dampingFraction: 1)


    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The skipped-speech notice is not here any more: it appeared above the
            // field the moment a greeting was transcribed and pushed the field and
            // the chips up, then dropped them again when it cleared. It now sits
            // in the moment row (InteractionBubblesView), which keeps its height.
            if let error = area.errorMessage {
                statusLine(icon: "exclamationmark.triangle", text: error, color: .statusWarning)
            }
            if !area.attachments.isEmpty {
                attachmentStrip
            }

            // One line: the field, then attach, settings and send. Answer now
            // lives on the bar (⌥↩); attaching a screenshot is the 📎.
            HStack(alignment: .bottom, spacing: 6) {
                // The system placeholder measured ~2.3:1 on the overlay and a styled
                // `prompt` is ignored by a plain macOS field, so the hint is drawn here.
                // The field is the main way to steer an answer: its hint must be readable.
                TextField("", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium, design: .rounded))
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            placeholderRow
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 6)))
                        }
                    }
                    .animation(Self.stateAnimation, value: text.isEmpty)
                    .tint(Color.statusInfo)
                    .lineLimit(1...4)
                    .focused($isFocused)
                    // The field draws its own focus state below; the system ring
                    // flashed on top of it on every click.
                    .focusEffectDisabled()
                    .onSubmit(send)
                    .onExitCommand {
                        text = ""
                        isFocused = false
                        onDismiss()
                    }
                    .accessibilityLabel("Ask AI, or tell it what to change in the answer")
                    .padding(.bottom, 5)

                trailingControls
            }
        }
        // A new line grows the text smoothly instead of jumping a line at a time
        // (inside the padding, so the hover spring below drives the box itself).
        .smoothHeight(duration: 0.2)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .onHover { isHovered = $0 }
        // A field you type into should read as one: a visible surface that
        // lifts a little on focus, with a top-lit hairline like the edge of a
        // pane of glass. Flat fills only — the overlay never stacks materials.
        .background(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(Color.primary.opacity(isFocused ? 0.075 : (isHovered ? 0.07 : 0.055)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [Color.primary.opacity(0.17), Color.primary.opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75
                )
        )
        // Focus: a soft inset halo under a crisp accent line, both fading in
        // together so the field reads as active without the surface changing hue.
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 3.5)
                .opacity(isFocused ? 1 : 0)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(stops: [.init(color: Color.primary.opacity(0.42), location: 0),
                                           .init(color: Color.primary.opacity(0.10), location: 0.45),
                                           .init(color: Color.primary.opacity(0.22), location: 1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.9
                )
                .opacity(isFocused ? 1 : 0)
        )
        // Focus lifts the whole box a little off the panel: a soft shadow that
        // eases in with the accent edge.
        .compositingGroup()
        // The box breathes out a little under the pointer and settles back
        // when it leaves. Scale, not padding: growing its height pushed the
        // chips above it up and down. A critically damped spring (no
        // overshoot, 0.4s response), anchored at the bottom edge.
        .scaleEffect(isAtRest && !reduceMotion ? 0.985 : 1, anchor: .bottom)
        // Hover and focus happen tens of times a meeting: a short strong
        // ease-out (180ms) reads as instant feedback, never as a wait.
        .animation(OverlayMotion.surface(0.18), value: isFocused)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Self.breathe, value: isHovered)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Self.breathe, value: isAtRest)
        .animation(Self.stateAnimation, value: area.attachments)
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

    private var placeholderRow: some View {
        HStack(spacing: 8) {
            Text(placeholder)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(Color.primary.opacity(0.55))
                .lineLimit(1)
                .id(placeholder)
                .transition(.opacity)
            // Steady while hovering; it leaves only once you type.
            if isListening && !isFocused {
                GlobalShortcutKeycap(id: "note")
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var trailingControls: some View {
        HStack(spacing: 4) {
            // Always laid out, only painted when wanted: adding and removing
            // them resized the text field and reflowed the whole row on
            // every hover, which read as stutter.
            // A screenshot, not a file: the paperclip read as "attach a file".
            ComposerRoundButton(icon: "plus.viewfinder",
                                style: .ghost(isActive: area.isSelecting)) {
                area.selectArea()
            }
            .disabled(area.isSelecting || !area.canAddAttachment)
            .help("Add a screenshot to your question: drag an area, click a window, or F for the whole screen (\(MeetingShortcut.selectAreaLabel))")
            .accessibilityLabel("Add a screenshot")
            .shortcutHint("selectArea")
            .controlReveal(!isAtRest, delay: 0)
            ComposerRoundButton(icon: "slider.horizontal.3",
                                style: .ghost(isActive: showsQuickSettings)) {
                showsQuickSettings.toggle()
            }
            .help("Quick settings")
            .accessibilityLabel("Quick settings")
            .controlReveal(!isAtRest, delay: 0.03)
            .popover(isPresented: $showsQuickSettings, arrowEdge: .bottom) {
                QuickSettingsPanel()
                    .followsStealthMode()
            }
            ComposerRoundButton(icon: "arrow.up", style: .solid(isReady: canSend), action: send)
                .disabled(!canSend)
                .help("Send (Return)")
                .accessibilityLabel("Send")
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
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
    }

    /// The screenshots that go with the next question: small thumbnails,
    /// each removable, and a + tile to add another (up to four).
    private var attachmentStrip: some View {
        HStack(alignment: .center, spacing: 8) {
            ForEach(Array(area.attachments.enumerated()), id: \.element.id) { index, attachment in
                AttachmentThumbnail(image: attachment.thumbnail,
                                    number: area.attachments.count > 1 ? index + 1 : nil,
                                    onRemove: { area.remove(attachment.id) })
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
        ComposerPill(title: title, icon: icon, hint: hint, isPrimary: isPrimary,
                     isEnabled: isEnabled, action: action)
            .help(help)
            .accessibilityLabel(title)
    }
}

// MARK: - Screenshot thumbnail

/// One screenshot waiting in the composer. At rest it is just the picture;
/// hovering dims it a little and brings in a remove button. In, a short
/// ease-out; out, quicker, so the control never lingers under the pointer.
private struct AttachmentThumbnail: View {
    let image: NSImage
    let number: Int?
    let onRemove: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

    var body: some View {
        thumbnail
            // Hover covers the remove dot that hangs past the corner too, so
            // reaching for it never makes it disappear.
            .padding(7)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .animation(isHovered ? OverlayMotion.surface(0.15) : OverlayMotion.surface(0.1), value: isHovered)
            .padding(-7)
    }

    private var thumbnail: some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 58, height: 40)
            .overlay(Color.black.opacity(isHovered ? 0.28 : 0))
            .clipShape(Self.shape)
            .overlay(Self.shape.strokeBorder(Color.primary.opacity(isHovered ? 0.34 : 0.18), lineWidth: 0.6))
            .overlay(alignment: .bottomLeading) {
                if let number {
                    Text("\(number)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(Color.brandOrange))
                        .padding(3)
                }
            }
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.black.opacity(0.78)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                        // A larger invisible target than the dot itself.
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.overlayPress)
                .padding(-6)
                .offset(x: 5, y: -5)
                .opacity(isHovered ? 1 : 0)
                .scaleEffect(isHovered || reduceMotion ? 1 : 0.7, anchor: .center)
                .allowsHitTesting(isHovered)
                .help("Remove this screenshot")
                .accessibilityLabel("Remove screenshot \(number ?? 1)")
            }
    }
}

// MARK: - Composer controls

private extension Color {
    /// Ink for the solid info-blue. In dark mode that blue is light (#7DD3FC),
    /// where white text reads at under 2:1; a deep navy clears 9:1. In light
    /// mode the blue is dark and white is right.
    static func inkOnInfo(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.03, green: 0.15, blue: 0.26) : .white
    }

    /// The accent fill, lit a touch from above.
    static var infoFill: LinearGradient {
        LinearGradient(colors: [.statusInfo, Color.statusInfo.opacity(0.86)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// A hairline that catches light along the top edge of a solid control.
    static var topLitEdge: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// "Answer now" / "Add screenshot": a capsule with its key inside. The primary
/// one is solid accent; the other is a quiet fill that lifts on hover. Press
/// feedback comes from `.overlayPress`; hover is a short critically-damped fade.
private struct ComposerPill: View {
    let title: String
    let icon: String
    let hint: String?
    let isPrimary: Bool
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var lifted: Bool { isHovering && isEnabled }

    private var keycapTone: Keycap.Tone {
        guard isPrimary else { return .neutral }
        return colorScheme == .dark ? .onBrightAccent : .onAccent
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                // One line at its natural width: in a narrow panel the label
                // wrapped ("Answer / now") and stretched the capsule.
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if let hint {
                    Keycap(hint, tone: keycapTone)
                }
            }
            .foregroundStyle(isPrimary ? Color.inkOnInfo(colorScheme) : Color.primary.opacity(0.88))
            .padding(.leading, 11)
            .padding(.trailing, hint == nil ? 12 : 7)
            .frame(height: 28)
            .background(background)
            .overlay(edge)
            .shadow(color: Color.statusInfo.opacity(isPrimary && isEnabled ? 0.22 : 0), radius: 5, y: 1.5)
            .contentShape(Capsule())
        }
        .buttonStyle(.overlayPress)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { isHovering = $0 }
        .animation(OverlayMotion.hover, value: lifted)
    }

    @ViewBuilder private var background: some View {
        if isPrimary {
            Capsule().fill(Color.infoFill)
                .overlay(Capsule().fill(Color.white.opacity(lifted ? 0.16 : 0)))
        } else {
            Capsule().fill(Color.primary.opacity((colorScheme == .dark ? 0.08 : 0.06) + (lifted ? 0.05 : 0)))
        }
    }

    @ViewBuilder private var edge: some View {
        if isPrimary {
            Capsule().strokeBorder(Color.topLitEdge, lineWidth: 0.75)
        } else {
            Capsule().strokeBorder(
                LinearGradient(colors: [Color.primary.opacity(0.16), Color.primary.opacity(0.06)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.75
            )
        }
    }
}

/// Shows or hides a control by painting only: opacity, scale and a touch of
/// blur, never layout, so the row does not move while the pointer is on it.
/// Reveals quickly and leaves a little slower-fading so a pointer skimming the
/// edge does not strobe it.
private struct ControlReveal: ViewModifier {
    let isShown: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            // Settles from just under full size (never from far away), and
            // under Reduce Motion only fades.
            .scaleEffect(isShown || reduceMotion ? 1 : OverlayMotion.badgeScale, anchor: .trailing)
            .blur(radius: isShown || reduceMotion ? 0 : OverlayMotion.swapBlur)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            .animation(
                isShown
                    ? OverlayMotion.surface(0.18).delay(delay)
                    : OverlayMotion.surface(OverlayMotion.quick),
                value: isShown
            )
    }
}

private extension View {
    func controlReveal(_ isShown: Bool, delay: Double) -> some View {
        modifier(ControlReveal(isShown: isShown, delay: delay))
    }
}

/// The two round controls at the end of the row. `ghost` has no fill until you
/// hover it or its popover is open; `solid` fades from a quiet disc to the
/// accent when there is something to send, so "ready" is visible before the
/// pointer gets there.
private struct ComposerRoundButton: View {
    enum Style {
        case ghost(isActive: Bool)
        case solid(isReady: Bool)
    }

    let icon: String
    let style: Style
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isActive: Bool {
        if case .ghost(let active) = style { return active }
        return false
    }

    private var isReady: Bool {
        if case .solid(let ready) = style { return ready }
        return false
    }

    private var isSolid: Bool {
        if case .solid = style { return true }
        return false
    }

    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue

    /// Refined: Send is the orange disc, as in the reference layout.
    private var isEmberSend: Bool { OverlayLayoutStyle.resolve(layoutRaw) == .refined && isSolid }

    private var readyFill: AnyShapeStyle {
        isEmberSend ? AnyShapeStyle(Color.brandOrange) : AnyShapeStyle(Color.infoFill)
    }

    private var readyGlow: Double { isReady && !isEmberSend ? 0.22 : 0 }

    private var iconInk: Color {
        if isEmberSend { return .white }
        if isReady { return .inkOnInfo(colorScheme) }
        if isActive { return .statusInfo }
        return isHovering && isEnabled ? .primary.opacity(0.9) : .secondary.opacity(0.85)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(iconInk)
                .frame(width: 32, height: 32)
                .background(
                    Circle().fill(Color.primary.opacity(restingFill))
                        .overlay(Circle().fill(readyFill).opacity(isReady || isEmberSend ? 1 : 0))
                        .overlay(Circle().fill(Color.statusInfo.opacity(isActive ? 0.16 : 0)))
                )
                .overlay(Circle().strokeBorder(Color.topLitEdge, lineWidth: 0.75).opacity(isReady ? 1 : 0))
                .shadow(color: Color.statusInfo.opacity(readyGlow), radius: 5, y: 1.5)
                // Send arms the moment there is something to send: it fills
                // and settles up to full size, so "ready" is felt, not hunted for.
                .scaleEffect(isSolid && !isReady && !reduceMotion ? 0.92 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.overlayPress)
        .onHover { isHovering = $0 }
        .animation(OverlayMotion.hover, value: isHovering)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0.15), value: isReady)
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: isActive)
    }

    /// The disc behind a ghost button (nothing until hovered) or an idle send.
    private var restingFill: Double {
        switch style {
        case .ghost: return isHovering && isEnabled ? 0.08 : 0
        case .solid: return colorScheme == .dark ? 0.08 : 0.06
        }
    }
}

/// A quiet keyboard-shortcut label ("⌥⌘N").
struct KeyHint: View {
    let label: String
    init(_ label: String) { self.label = label }

    // Drawn as the shared keycap, so every shortcut in the overlay looks alike.
    var body: some View {
        Keycap(label)
    }
}
