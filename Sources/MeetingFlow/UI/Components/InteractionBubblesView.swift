import SwiftUI

// MARK: - Live Answer Controls

/// Horizontal row of focused answer controls shown below each completed AI response.
/// Each action reshapes the current answer without starting a second answer flow.
/// Each AI request is metered by the server and replaces the current response.
struct InteractionBubblesView: View {

    @ObservedObject var responseManager: ResponseManager
    @ObservedObject var subscriptionService: SubscriptionService
    /// Catch me up and Ask them belong to a running meeting.
    var isListening: Bool = false
    @ObservedObject private var profileManager = ProfileManager.shared
    /// Committed turns only (it does not republish on live partial words).
    @ObservedObject private var context = ConversationContextManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the row offers changes with the moment of the meeting, so it never
    /// shows controls that cannot help right now.
    enum Moment: Equatable { case writing, answer, listening, none }

    var moment: Moment {
        if responseManager.isGenerating || responseManager.isGeneratingIntent { return .writing }
        if let answer = responseManager.displayedResponse, subscriptionService.canStartBillableRequest,
           !(isListening && otherPersonSpokeSince(answer.timestamp)) {
            return .answer
        }
        if isListening { return .listening }
        return .none
    }

    /// The other person has said something new since this answer: the meeting
    /// moved on, so the row offers the listening actions again instead of
    /// refining an answer to an earlier question.
    private func otherPersonSpokeSince(_ date: Date) -> Bool {
        guard let last = context.history.last(where: { $0.speaker == .interviewer }) else { return false }
        return last.timestamp > date
    }

    /// Kept for callers that only ask whether the refine chips are up.
    var isVisible: Bool { moment == .answer }

    /// The shared core's focused tasks: `recap` summarises only what people
    /// said, `discovery` returns one question worth asking them.
    static let catchUpTask = "recap"
    static let askThemTask = "discovery"

    var body: some View {
        Group {
            switch moment {
            case .writing:
                HStack(spacing: 8) {
                    MomentPill(title: "Stop", icon: "stop.fill", keys: "Esc") {
                        _ = responseManager.stopGenerating()
                    }
                    .help("Stop the answer; what is written stays (Esc)")
                    if responseManager.isGeneratingIntent {
                        ShimmerText(text: "Refining answer…", font: .system(size: 10, weight: .medium))
                    }
                    Spacer(minLength: 0)
                }
            case .answer:
                // Chips wrap to a second line in a narrow column instead of
                // being cut off at the edge. Regenerate sits on the answer's
                // own header (top right), with the pager and category.
                // Every chip stays one click away: hunting in a menu mid-meeting
                // was slower than scanning the row. Chips wrap in a narrow column.
                FlowLayout(spacing: 6) {
                    refineChips
                    // Why the last chip left the answer as it was. Same one-line
                    // style as the skipped-reply note in the listening row.
                    if let notice = responseManager.controlNotice {
                        Label(notice, systemImage: "info.circle")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(height: 22)
                            .help(notice)
                            .transition(.opacity)
                    }
                    // Shortcuts exist only during a meeting (not observed:
                    // STTService republishes on every partial word).
                    if isListening {
                        KeyHint("Hold ⌥⌘")
                            .fixedSize()
                            .frame(height: 22)
                            .help("Hold ⌥⌘ to see each chip's number, then press ⌥⌘ and the number")
                    }
                }
                // The answer card leads; the refine chips wait a step behind it.
                .opacity(0.72)
            case .listening:
                // The chips on one line, the reason below them in full: beside
                // the chips it was cut to "…what the other p…" at 11pt grey.
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        MomentPill(title: "Catch me up", icon: "arrow.counterclockwise") {
                            responseManager.runMeetingTask(Self.catchUpTask)
                        }
                        .help("What has been said so far, in at most three lines. Uses AI credits.")
                        // Not "Ask them": next to Clarify that read as the same thing.
                        // This one is a question for you to ask them.
                        MomentPill(title: "Your question", icon: "person.wave.2") {
                            responseManager.runMeetingTask(Self.askThemTask)
                        }
                        .help("A good question for you to ask them now. Uses AI credits.")
                        Spacer(minLength: 0)
                    }
                    .disabled(!responseManager.canRunMeetingTask)
                    if let notice = responseManager.skippedReplyNotice {
                        Label(notice, systemImage: "info.circle")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 12.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.primary.opacity(0.85))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help(notice)
                            .transition(.opacity.combined(with: .offset(y: 4)))
                            .animation(.easeOut(duration: 0.18), value: notice)
                    }
                }
            case .none:
                EmptyView()
            }
        }
        // A quick fade between moments: the row is seen all meeting long, so it
        // must never slide or bounce.
        .transition(.opacity)
        .animation(.easeOut(duration: 0.15), value: moment)
    }

    private var canRefine: Bool {
        subscriptionService.canTapIntentBubble && subscriptionService.canPerformAction("intentBubble")
    }

    @ViewBuilder
    private var refineChips: some View {
        ForEach(Array(InteractionIntent.available(for: profileManager.activeProfile.meetingType).enumerated()), id: \.element.id) { index, intent in
            IntentBubbleButton(
                intent: intent,
                number: isListening && index < MeetingShortcut.refineKeyCodes.count ? index + 1 : nil,
                isEnabled: canRefine,
                isLoading: false
            ) {
                responseManager.generateIntentResponse(intent: intent)
            }
            // Chips arrive in a short cascade (35ms apart, ease-out), then
            // leave together with a plain fade.
            .transition(.asymmetric(
                insertion: AnyTransition.opacity.combined(with: .offset(y: 5))
                    .animation(.easeOut(duration: 0.2).delay(Double(index) * 0.035)),
                removal: .opacity
            ))
        }
    }
}

/// A plain action in the moment row: icon, label, and its key when it has one.
private struct MomentPill: View {
    let title: String
    let icon: String
    var keys: String? = nil
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                if let keys { KeyHint(keys) }
            }
            .foregroundStyle(isEnabled
                             ? (isHovered ? OverlayInk.primary(colorScheme) : OverlayInk.secondary(colorScheme))
                             : Color.primary.opacity(0.3))
            .padding(.horizontal, 11)
            .frame(height: 22)
            .background(Capsule().fill(Color.primary.opacity(isHovered ? 0.12 : 0.07)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.6))
            .contentShape(Capsule())
        }
        .buttonStyle(.overlayPress)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityLabel(title)
    }
}

/// ↻: a different version of the answer (⌥⌘6). The first press writes the
/// versions; after that each press shows the next one, and the count says where
/// you are. It replaced the "Generate alternates" / "More responses" footer.
struct RegenerateControl: View {
    @ObservedObject var responseManager: ResponseManager
    let showsNumber: Bool

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var hasVersions: Bool { !responseManager.alternatives.isEmpty }
    private var canRegenerate: Bool {
        hasVersions || responseManager.canLoadAlternativesOnDemand
    }

    var body: some View {
        if responseManager.isGeneratingAlternatives || canRegenerate || responseManager.alternativeErrorMessage != nil {
            Button {
                if hasVersions {
                    responseManager.cycleToNextAlternative()
                } else if responseManager.canLoadAlternativesOnDemand {
                    responseManager.loadAlternativesForCurrentResponse()
                }
            } label: {
                HStack(spacing: 4) {
                    if responseManager.isGeneratingAlternatives {
                        ProgressView().controlSize(.mini).scaleEffect(0.6)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .numberedSlot(showsNumber ? MeetingShortcut.alternatesNumber : nil, size: 14)
                    }
                    if hasVersions {
                        Text("\(responseManager.selectedAlternativeIndex + 1)/\(responseManager.alternatives.count + 1)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(isHovered ? OverlayInk.primary(colorScheme) : OverlayInk.secondary(colorScheme))
                .padding(.horizontal, hasVersions ? 9 : 0)
                .frame(minWidth: 26, minHeight: 26)
                .background(Capsule().fill(Color.primary.opacity(isHovered ? 0.12 : 0.07)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.6))
                .contentShape(Capsule())
            }
            .buttonStyle(.overlayPress)
            .disabled(responseManager.isGeneratingAlternatives)
            .onHover { isHovered = $0 }
            .help(responseManager.alternativeErrorMessage
                  ?? (hasVersions ? "Next version (\(MeetingShortcut.alternatesLabel))"
                                  : "Regenerate: write another version (\(MeetingShortcut.alternatesLabel))"))
            .accessibilityLabel(hasVersions ? "Next version" : "Regenerate")
            .fixedSize()
        }
    }
}

// MARK: - Intent Bubble Button

/// A single pill-shaped interaction button with icon, label, hover/press effects.
private struct IntentBubbleButton: View {

    let intent: InteractionIntent
    /// The ⌥⌘ number that runs this chip during a meeting.
    var number: Int? = nil
    let isEnabled: Bool
    let isLoading: Bool
    let action: () -> Void

    @State private var isHovered = false
    @State private var isPressed = false
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Neutral, like the rest of the overlay's chrome: blue chips competed with
    /// the answer for the eye. Primary on hover says the chip is live.
    private var labelStyle: Color {
        guard isEnabled else { return Color.primary.opacity(0.3) }
        return isHovered ? OverlayInk.primary(colorScheme) : OverlayInk.secondary(colorScheme)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                // The number shows only while ⌥⌘ is held, in the icon's place.
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: intent.icon)
                        .font(.system(size: 9.5, weight: .semibold))
                        .numberedSlot(number, size: 14)
                }
                Text(intent.label)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(labelStyle)
            .padding(.horizontal, 11)
            .frame(height: 22)
            .background {
                if #unavailable(macOS 26.0) {
                    ZStack {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.40))
                        Capsule().fill(Color.primary.opacity(isHovered ? 0.06 : 0))
                        Capsule().fill(Color.primary.opacity(0.08))
                    }
                }
            }
            .overlay {
                if #unavailable(macOS 26.0) {
                    ZStack {
                        Capsule()
                            .stroke(Color.white.opacity(colorScheme == .light ? 0.25 : 0.10), lineWidth: 0.5)
                        Capsule()
                            .strokeBorder(
                                Color.primary.opacity(isHovered ? 0.22 : 0.10),
                                lineWidth: 0.5
                            )
                    }
                }
            }
            // Critically damped: these springs were at a damping ratio of
            // ~0.45, so every hover and click wobbled the chip several times.
            .scaleEffect(isPressed ? 0.96 : (isHovered ? 1.02 : 1.0))
            .animation(
                reduceMotion ? .easeInOut(duration: 0.1) : OverlayMotion.hover,
                value: isHovered
            )
            .animation(
                reduceMotion ? .easeInOut(duration: 0.08) : OverlayMotion.press,
                value: isPressed
            )
        }
        .buttonStyle(.plain)
        .meetingFlowCapsuleGlass()
        .disabled(!isEnabled)
        .onHover { hovering in
            isHovered = hovering
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
        .help(number.map { "\(intent.label) (\(MeetingShortcut.refineLabel($0 - 1)))" } ?? intent.label)
        .accessibilityLabel("\(intent.label) — refine AI response")
        .accessibilityHint(isEnabled ? "Tap to \(intent.label.lowercased()) the current response" : "Cooling down, please wait")
    }
}

// MARK: - Loading State Variant

/// Shows during intent generation — a compact shimmer bar replacing the bubbles.
struct InteractionBubblesLoadingView: View {

    @ObservedObject var responseManager: ResponseManager

    var body: some View {
        if responseManager.isGeneratingIntent {
            HStack(spacing: 6) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.statusInfo)
                ShimmerText(text: "Refining answer…", font: .system(size: 10, weight: .medium))
            }
            .padding(.top, 6)
            .transition(.textSwap)
        }
    }
}

#Preview("Live Answer Controls") {
    VStack(spacing: 16) {
        Text("AI Response would appear above")
            .foregroundStyle(.secondary)
            .font(.caption)

        InteractionBubblesView(
            responseManager: .shared,
            subscriptionService: .shared
        )
    }
    .padding()
    .frame(width: 400)
    .background(Color.primary.opacity(0.06))
}
