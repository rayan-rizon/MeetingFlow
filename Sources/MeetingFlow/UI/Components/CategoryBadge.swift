import SwiftUI

// MARK: - CategoryBadge

/// Pill-shaped badge with a category-specific icon.
struct CategoryBadge: View {

    let category: QuestionCategory

    /// One neutral tone for every category: the label says the type, and a
    /// hue per type put a ninth colour on the answer card.
    private var config: BadgeConfig {
        switch category {
        case .behavioral: BadgeConfig(icon: "person.2.fill", label: "Behavioral")
        case .technical: BadgeConfig(icon: "chevron.left.forwardslash.chevron.right", label: "Technical")
        case .systemDesign: BadgeConfig(icon: "cpu.fill", label: "System Design")
        case .caseStudy: BadgeConfig(icon: "puzzlepiece.extension.fill", label: "Case Study")
        case .situational: BadgeConfig(icon: "lightbulb.fill", label: "Situational")
        case .competency: BadgeConfig(icon: "star.fill", label: "Competency")
        case .cultureFit: BadgeConfig(icon: "heart.fill", label: "Culture Fit")
        case .smallTalk: BadgeConfig(icon: "bubble.left.fill", label: "Small Talk")
        case .roleplay: BadgeConfig(icon: "theatermasks.fill", label: "Role Play")
        case .unknown: BadgeConfig(icon: "questionmark.circle.fill", label: "General")
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: config.icon)
                .font(.system(size: 8, weight: .semibold))
            Text(config.label)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
    }

    private struct BadgeConfig {
        let icon: String
        let label: String
    }
}

// MARK: - Confidence Pill

struct ConfidencePill: View {
    let confidence: Float
    @Environment(\.colorScheme) var colorScheme

    private var color: Color {
        let isLight = colorScheme == .light
        if confidence >= 0.8 { 
            return isLight ? Color(red: 0, green: 0.6, blue: 0.2) : .statusSuccess
        }
        if confidence >= 0.5 { 
            return isLight ? Color(red: 0.8, green: 0.5, blue: 0) : .brandOrange
        }
        return isLight ? Color(red: 0.8, green: 0, blue: 0) : .statusDanger
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "brain.head.profile")
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(color.opacity(0.7))
                        .frame(width: geo.size.width * CGFloat(min(max(confidence, 0), 1)))
                }
            }
            .frame(width: 30, height: 4)
        }
    }
}

// MARK: - Language Badge

/// Badge for displaying the current STT language.
struct LanguageBadge: View {
    let languageCode: String
    
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "globe")
                .font(.system(size: 8, weight: .semibold))
            Text(languageCode.uppercased())
                .font(.system(size: 9, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
    }
}

#Preview("Badges") {
    VStack(spacing: 8) {
        ForEach(QuestionCategory.allCases, id: \.self) { cat in
            CategoryBadge(category: cat)
        }
        ConfidencePill(confidence: 0.92)
        ConfidencePill(confidence: 0.6)
        ConfidencePill(confidence: 0.3)
    }
    .padding()
}
