import SwiftUI

/// Compact, zero-provider guidance that stays visible while the candidate answers.
struct LiveInterviewGuidanceView: View {
    @ObservedObject private var guidance = LiveInterviewGuidanceService.shared
    @ObservedObject private var profileManager = ProfileManager.shared
    @Environment(\.colorScheme) private var colorScheme

    private var completedCount: Int {
        guidance.checklistItems.filter(\.isCovered).count
    }

    var body: some View {
        if profileManager.activeProfile.meetingType == .interview && (!guidance.checklistItems.isEmpty || guidance.recovery != nil || guidance.answerCoverage != nil || guidance.clarification != nil || guidance.delivery != nil) {
            VStack(alignment: .leading, spacing: 8) {
                if let recovery = guidance.recovery {
                    HStack(spacing: 6) {
                        Image(systemName: recoveryIcon)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.brandOrange)
                        Text(recovery.label)
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Follow-up recovery: \(recovery.label)")
                }

                if let clarification = guidance.clarification {
                    GuidanceCue(
                        icon: clarification.kind == .clarify ? "questionmark.bubble.fill" : "arrowshape.turn.up.right.fill",
                        label: clarification.kind == .clarify ? "Clarify first" : "State assumption",
                        prompt: clarification.prompt,
                        color: .brandOrange
                    )
                }

                if let delivery = guidance.delivery {
                    GuidanceCue(
                        icon: "arrow.right.circle.fill",
                        label: "Answer coach",
                        prompt: delivery.prompt,
                        color: .statusSuccess
                    )
                }

                if let coverage = guidance.answerCoverage {
                    AnswerCoverageView(coverage: coverage)
                }

                if !guidance.checklistItems.isEmpty {
                    HStack {
                        Text("Your answer checklist")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                        Spacer()
                        Text("\(completedCount)/\(guidance.checklistItems.count)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    }
                    // Measured 4.8:1 at 10pt as `.secondary` at 0.85; a label this small
                    // needs to clear 7:1 to be read at arm's length.
                    .foregroundStyle(.primary.opacity(0.62))

                    VStack(alignment: .leading, spacing: 6) {
                        // The checklist sits above the answer; it must never be
                        // what the candidate reads instead of the answer.
                        ForEach(guidance.checklistItems.prefix(4), id: \.id) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Image(systemName: item.isCovered ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(item.isCovered ? .statusSuccess : .secondary.opacity(0.7))
                                Text(item.text)
                                    .font(.system(size: 12, weight: item.isCovered ? .regular : .medium))
                                    // Below the answer's own brightness: unchecked items were
                                    // full `.primary` (14:1, brighter than the answer itself).
                                    .foregroundStyle(item.isCovered ? Color.secondary : Color.primary.opacity(0.74))
                                    .strikethrough(item.isCovered, color: .secondary.opacity(0.5))
                                    .lineLimit(2)
                                    .truncationMode(.tail)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(item.text), \(item.isCovered ? "covered" : "not covered")")
                        }
                    }
                }
            }
            // No card: guidance is a footnote to the answer, not a second panel
            // competing with it. A hairline above sets it apart.
            .padding(.top, 8)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5)
            }
            .transition(.opacity)
        }
    }

    private var recoveryIcon: String {
        switch guidance.recovery?.mode {
        case .continuePrevious: return "arrow.turn.down.right"
        case .directFollowUp: return "scope"
        case .correctPrevious: return "arrow.triangle.2.circlepath"
        case .interruptedFollowUp: return "arrowshape.turn.up.right.fill"
        case .freshQuestion, .none: return "arrow.right"
        }
    }
}

private struct GuidanceCue: View {
    let icon: String
    let label: String
    let prompt: String
    let color: Color

    var body: some View {
        // Colour on the icon only; the words read as quiet guidance, not alerts.
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
            Text(prompt)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(prompt)")
    }
}

/// One quiet line under the answer: which parts the answer has covered.
/// Neutral text, with colour only on the check of a covered part.
private struct AnswerCoverageView: View {
    let coverage: AnswerCoverageState

    var body: some View {
        HStack(spacing: 12) {
            Text("Covers")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
            ForEach(coverage.items) { item in
                // State reads from the glyph as well as the colour, so it
                // survives colour blindness and a dimmed backdrop.
                HStack(spacing: 4) {
                    Image(systemName: item.isCovered ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(item.isCovered ? Color.statusSuccess.opacity(0.8) : Color.secondary.opacity(0.55))
                    Text(item.text)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(item.isCovered ? .secondary : .tertiary)
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.text), \(item.isCovered ? "covered" : "not covered")")
            }
            Spacer(minLength: 0)
            Text("\(coverage.completedCount)/\(coverage.items.count)")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your \(coverage.label) answer coverage")
    }
}

#Preview("Live Interview Guidance") {
    LiveInterviewGuidanceView()
        .padding()
        .frame(width: 420)
        .background(Color.primary.opacity(0.06))
}
