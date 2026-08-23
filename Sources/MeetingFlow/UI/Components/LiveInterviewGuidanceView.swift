import SwiftUI

/// Compact, zero-provider guidance that stays visible while the candidate answers.
struct LiveInterviewGuidanceView: View {
    @ObservedObject private var guidance = LiveInterviewGuidanceService.shared
    @Environment(\.colorScheme) private var colorScheme

    private var completedCount: Int {
        guidance.checklistItems.filter(\.isCovered).count
    }

    var body: some View {
        if !guidance.checklistItems.isEmpty || guidance.recovery != nil {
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

                if !guidance.checklistItems.isEmpty {
                    HStack {
                        Text("QUESTION CHECKLIST")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .tracking(0.9)
                        Spacer()
                        Text("\(completedCount)/\(guidance.checklistItems.count)")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(.secondary.opacity(0.85))

                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(guidance.checklistItems, id: \.id) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Image(systemName: item.isCovered ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(item.isCovered ? .statusSuccess : .secondary.opacity(0.7))
                                Text(item.text)
                                    .font(.system(size: 10.5, weight: item.isCovered ? .regular : .medium))
                                    .foregroundStyle(item.isCovered ? .secondary : .primary)
                                    .strikethrough(item.isCovered, color: .secondary.opacity(0.5))
                                    .fixedSize(horizontal: false, vertical: true)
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

#Preview("Live Interview Guidance") {
    LiveInterviewGuidanceView()
        .padding()
        .frame(width: 420)
        .background(.ultraThinMaterial)
}
