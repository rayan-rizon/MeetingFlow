import SwiftUI

// MARK: - Live Answer Controls

/// Horizontal row of focused answer controls shown below each completed AI response.
/// Each action reshapes the current answer without starting a second answer flow.
/// Each AI request is metered by the server and replaces the current response.
struct InteractionBubblesView: View {

    @ObservedObject var responseManager: ResponseManager
    @ObservedObject var subscriptionService: SubscriptionService
    @ObservedObject private var profileManager = ProfileManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Only show when there's a completed response, not streaming, and credits remain.
    var isVisible: Bool {
        !responseManager.isGenerating &&
        !responseManager.isGeneratingIntent &&
        responseManager.displayedResponse != nil &&
        subscriptionService.canStartBillableRequest
    }

    var body: some View {
        if isVisible {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("REFINE ANSWER")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary.opacity(0.8))
                        .tracking(0.9)
                    Spacer(minLength: 6)
                    // One hint for the whole row; each chip carries its number.
                    // Shortcuts exist only while a meeting runs (not observed:
                    // STTService republishes on every partial word).
                    if STTService.shared.isListening {
                        KeyHint("⌥⌘ 1–\(InteractionIntent.available(for: profileManager.activeProfile.meetingType).count)")
                            .help("Press ⌥⌘ and a chip's number to use it without the mouse")
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    refineControls
                }
            }
            .padding(.top, 6)
        }
    }

    private var refineControls: some View {
        Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 6) {
                    refineControlsBody
                }
            } else {
                refineControlsBody
            }
        }
    }

    private var refineControlsBody: some View {
        HStack(spacing: 6) {
            ForEach(Array(InteractionIntent.available(for: profileManager.activeProfile.meetingType).enumerated()), id: \.element.id) { index, intent in
                IntentBubbleButton(
                    intent: intent,
                    number: STTService.shared.isListening && index < MeetingShortcut.refineKeyCodes.count ? index + 1 : nil,
                    isEnabled: subscriptionService.canTapIntentBubble &&
                               subscriptionService.canPerformAction("intentBubble"),
                    isLoading: false
                ) {
                    responseManager.generateIntentResponse(intent: intent)
                }
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .opacity
                          )
                )
                .animation(
                    reduceMotion
                        ? .easeInOut(duration: 0.2)
                        : .interpolatingSpring(stiffness: 280, damping: 22)
                            .delay(Double(index) * 0.04),
                    value: isVisible
                )
            }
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

    private var accentColor: Color {
        if colorScheme == .light {
            // Darker, more saturated blue for better legibility on light backgrounds
            return Color(hue: 0.58, saturation: 0.70, brightness: 0.60)
        } else {
            // Original soft pastel blue for dark mode
            return Color(hue: 0.58, saturation: 0.45, brightness: 0.85)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let number {
                    Text("\(number)")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 13, height: 13)
                        .background(Circle().fill(accentColor.opacity(0.16)))
                        .accessibilityHidden(true)
                }
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: intent.icon)
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(intent.label)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(isEnabled ? accentColor : accentColor.opacity(0.4))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                if #unavailable(macOS 26.0) {
                    ZStack {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.40))
                        Capsule().fill(accentColor.opacity(isHovered ? 0.12 : 0.05))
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
                                accentColor.opacity(isHovered ? 0.45 : 0.25),
                                lineWidth: isHovered ? 0.8 : 0.4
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
