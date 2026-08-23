import SwiftUI

// MARK: - Live Answer Controls

/// Horizontal row of focused answer controls shown below each completed AI response.
/// Each action reshapes the current answer without starting a second answer flow.
/// Each tap consumes 0.5 credit (FlashLite model) and replaces the current response.
struct InteractionBubblesView: View {

    @ObservedObject var responseManager: ResponseManager
    @ObservedObject var subscriptionService: SubscriptionService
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
                Text("REFINE ANSWER")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.8))
                    .tracking(0.9)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(InteractionIntent.allCases.enumerated()), id: \.element.id) { index, intent in
                            IntentBubbleButton(
                                intent: intent,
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
            .padding(.top, 6)
        }
    }
}

// MARK: - Intent Bubble Button

/// A single pill-shaped interaction button with icon, label, hover/press effects.
private struct IntentBubbleButton: View {

    let intent: InteractionIntent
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
            .background(
                ZStack {
                    // 1. Foundation
                    Capsule()
                        .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.40))
                    
                    // 2. Tint reflection
                    Capsule()
                        .fill(accentColor.opacity(isHovered ? 0.12 : 0.05))
                    
                    // 3. Glass material
                    Capsule()
                        .fill(.thinMaterial)
                }
            )
            .overlay(
                ZStack {
                    // Crisp Specular Edge
                    Capsule()
                        .stroke(Color.white.opacity(colorScheme == .light ? 0.25 : 0.10), lineWidth: 0.5)
                    
                    // Tinted Border
                    Capsule()
                        .strokeBorder(
                            accentColor.opacity(isHovered ? 0.45 : 0.25),
                            lineWidth: isHovered ? 0.8 : 0.4
                        )
                }
            )
            .scaleEffect(isPressed ? 0.95 : (isHovered ? 1.04 : 1.0))
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.1)
                    : .interpolatingSpring(stiffness: 400, damping: 18),
                value: isHovered
            )
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.08)
                    : .interpolatingSpring(stiffness: 500, damping: 20),
                value: isPressed
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            isHovered = hovering
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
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
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                Text("Refining answer…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 6)
            .transition(.opacity)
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
    .background(.ultraThinMaterial)
}
