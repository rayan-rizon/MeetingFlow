import SwiftUI

// MARK: - CategoryBadge

/// Pill-shaped badge with category-specific color and icon.
struct CategoryBadge: View {

    let category: QuestionCategory

    private var config: BadgeConfig {
        switch category {
        case .behavioral:
            return BadgeConfig(icon: "person.2.fill", label: "Behavioral",
                             color: Color(hue: 0.78, saturation: 0.50, brightness: 0.75))
        case .technical:
            return BadgeConfig(icon: "chevron.left.forwardslash.chevron.right", label: "Technical",
                             color: Color(hue: 0.58, saturation: 0.55, brightness: 0.80))
        case .systemDesign:
            return BadgeConfig(icon: "cpu.fill", label: "System Design",
                             color: Color(hue: 0.72, saturation: 0.55, brightness: 0.80))
        case .caseStudy:
            return BadgeConfig(icon: "puzzlepiece.extension.fill", label: "Case Study",
                             color: Color(hue: 0.50, saturation: 0.55, brightness: 0.80))
        case .situational:
            return BadgeConfig(icon: "lightbulb.fill", label: "Situational",
                             color: Color(hue: 0.48, saturation: 0.50, brightness: 0.75))
        case .competency:
            return BadgeConfig(icon: "star.fill", label: "Competency",
                             color: Color(hue: 0.12, saturation: 0.55, brightness: 0.85))
        case .cultureFit:
            return BadgeConfig(icon: "heart.fill", label: "Culture Fit",
                             color: Color(hue: 0.95, saturation: 0.45, brightness: 0.80))
        case .smallTalk:
            return BadgeConfig(icon: "bubble.left.fill", label: "Small Talk",
                             color: Color(hue: 0.35, saturation: 0.40, brightness: 0.70))
        case .roleplay:
            return BadgeConfig(icon: "theatermasks.fill", label: "Role Play",
                             color: Color(hue: 0.90, saturation: 0.50, brightness: 0.75))
        case .unknown:
            return BadgeConfig(icon: "questionmark.circle.fill", label: "General",
                             color: .secondary)
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: config.icon)
                .font(.system(size: 8, weight: .semibold))
            Text(config.label)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(config.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(config.color.opacity(0.12))
        )
        .overlay(
            Capsule()
                .stroke(config.color.opacity(0.2), lineWidth: 0.5)
        )
    }

    private struct BadgeConfig {
        let icon: String
        let label: String
        let color: Color
    }
}

// MARK: - Confidence Pill

/// Mini confidence indicator bar.
struct ConfidencePill: View {
    let confidence: Float   // 0.0–1.0

    private var color: Color {
        if confidence >= 0.8 { return .green }
        if confidence >= 0.5 { return .orange }
        return .red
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
                        .frame(width: geo.size.width * CGFloat(confidence))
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
