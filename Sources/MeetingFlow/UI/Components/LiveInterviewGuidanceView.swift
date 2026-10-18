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
                        Text(recovery.label)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.brandOrange)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Follow-up recovery: \(recovery.label)")
                }

                if let clarification = guidance.clarification {
                    GuidanceCue(
                        icon: clarification.kind == .clarify ? "questionmark.bubble.fill" : "arrowshape.turn.up.right.fill",
                        label: clarification.kind == .clarify ? "CLARIFY FIRST" : "STATE ASSUMPTION",
                        prompt: clarification.prompt,
                        color: .brandOrange
                    )
                }

                if let delivery = guidance.delivery {
                    GuidanceCue(
                        icon: "arrow.right.circle.fill",
                        label: "ANSWER COACH",
                        prompt: delivery.prompt,
                        color: .statusSuccess
                    )
                }

                if let coverage = guidance.answerCoverage {
                    AnswerCoverageView(coverage: coverage)
                }

                if !guidance.checklistItems.isEmpty {
                    HStack {
                        Text("YOUR ANSWER CHECKLIST")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .tracking(0.9)
                        Spacer()
                        Text("\(completedCount)/\(guidance.checklistItems.count)")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(.secondary.opacity(0.85))

                    VStack(alignment: .leading, spacing: 5) {
                        // The checklist sits above the answer; it must never be
                        // what the candidate reads instead of the answer.
                        ForEach(guidance.checklistItems.prefix(4), id: \.id) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Image(systemName: item.isCovered ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(item.isCovered ? .statusSuccess : .secondary.opacity(0.7))
                                Text(item.text)
                                    .font(.system(size: 10.5, weight: item.isCovered ? .regular : .medium))
                                    .foregroundStyle(item.isCovered ? .secondary : .primary)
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
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .transition(.opacity.combined(with: .move(edge: .top)))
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
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(0.7)
            Text(prompt)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(prompt)")
    }
}

private struct AnswerCoverageView: View {
    let coverage: AnswerCoverageState

    private var missingSummary: String? {
        let missing = coverage.items.filter { !$0.isCovered }.map(\.text)
        guard !missing.isEmpty, missing.count < coverage.items.count else { return nil }
        return "Still to cover: " + missing.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("YOUR \(coverage.label) COVERAGE")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.9)
                Spacer()
                Text("\(coverage.completedCount)/\(coverage.items.count)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(.secondary.opacity(0.85))

            FlowLayout(spacing: 5) {
                ForEach(coverage.items) { item in
                    // State reads from the glyph as well as the colour, so it
                    // survives colour blindness and a dimmed backdrop.
                    HStack(spacing: 3) {
                        Image(systemName: item.isCovered ? "checkmark" : "circle.dashed")
                            .font(.system(size: 7.5, weight: .heavy))
                        Text(item.text)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(item.isCovered ? .statusSuccess : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(item.isCovered ? Color.statusSuccess.opacity(0.12) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(item.isCovered ? Color.clear : Color.primary.opacity(0.14),
                                          style: StrokeStyle(lineWidth: 0.6, dash: [2, 2]))
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.text), \(item.isCovered ? "covered" : "not covered")")
                }
            }

            // Name what is still missing: "3/4" alone left the reader to work
            // out which chip was the grey one mid-answer.
            if let missing = missingSummary {
                Text(missing)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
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
