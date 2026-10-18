import SwiftUI

/// A sample answer that changes as Tone, Length and Bullet Points change, so
/// the choice is something you can see rather than a label you have to guess.
struct ResponseStylePreview: View {
    let tone: ResponseTone
    let length: ResponseLength
    let bullets: Bool
    let isInterview: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let sample = ResponseStyleSample.make(tone: tone, length: length, bullets: bullets, isInterview: isInterview)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("PREVIEW")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.0)
                    .foregroundStyle(Color.statusInfo)
                Text("\(tone.displayName) · \(length.displayName)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("Q")
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.statusInfo)
                Text(sample.question)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            FormattedResponseText(text: sample.answer, fontSize: 12.5, highlightsKeyLines: true)
                .lineSpacing(4)
                .id(sample.answer)
                .transition(.opacity)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.statusInfo.opacity(colorScheme == .dark ? 0.05 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.statusInfo.opacity(0.22), lineWidth: 0.7)
        )
        .animation(.easeInOut(duration: 0.2), value: sample.answer)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview answer: \(sample.answer)")
    }
}

/// Hand-written example answers. Real answers are written for each question;
/// these only show what the settings change.
enum ResponseStyleSample {
    struct Sample: Equatable {
        let question: String
        let answer: String
    }

    static func sentenceCount(for length: ResponseLength) -> Int {
        switch length {
        case .concise: 2
        case .detailed: 3
        case .comprehensive: 5
        }
    }

    static func make(tone: ResponseTone, length: ResponseLength, bullets: Bool, isInterview: Bool) -> Sample {
        let sentences = Array((isInterview ? interview(tone) : meeting(tone)).prefix(sentenceCount(for: length)))
        let answer: String
        if bullets, let lead = sentences.first, sentences.count > 1 {
            answer = ([lead] + sentences.dropFirst().map { "• " + $0 }).joined(separator: "\n")
        } else {
            answer = sentences.joined(separator: " ")
        }
        return Sample(
            question: isInterview ? "Tell me about a time you met a tight deadline." : "Can you give us a quick update on the launch?",
            answer: answer
        )
    }

    private static func interview(_ tone: ResponseTone) -> [String] {
        switch tone {
        case .formal: [
            "I would point to the release of our billing system, which had to ship within three weeks.",
            "I first agreed with stakeholders on the features that were truly required for launch.",
            "For example, reporting was deferred so the payment flows could be finished and tested properly.",
            "When an integration issue appeared, I escalated it early rather than absorbing the delay.",
            "We delivered on schedule, and the deferred features followed two weeks later.",
        ]
        case .casual: [
            "Sure, the one that comes to mind is a billing release we had three weeks to ship.",
            "First thing I did was sit down with the team and agree what really had to be in it.",
            "For example, we pushed reporting back so we could nail the payment flows.",
            "When an integration broke, I flagged it straight away instead of hoping it'd sort itself out.",
            "We shipped on time, and the nice-to-haves landed a couple of weeks later.",
        ]
        case .technical: [
            "A billing service rewrite with a three-week deadline and a fixed cut-over date.",
            "I scoped it to the payment flows on the critical path and deferred the reporting endpoints.",
            "For example, we ran the old and new services side by side behind a feature flag to compare every charge.",
            "When the tax provider rate-limited us, I added request batching and a retry queue.",
            "We cut over on schedule with zero failed charges, then shipped the deferred endpoints.",
        ]
        case .executive: [
            "The billing launch: three weeks, revenue on the line, no room to slip.",
            "I cut scope to what protected revenue and made the trade-offs explicit to leadership.",
            "For example, reporting moved to a second release so payments shipped fully tested.",
            "One vendor issue threatened the date; escalating early kept us on track.",
            "We launched on time with no lost revenue, and the deferred scope followed shortly after.",
        ]
        case .balanced: [
            "One example is a billing release we had three weeks to ship.",
            "I started by agreeing with stakeholders on what had to be in the first version.",
            "For example, we moved reporting to a later release so payments could be tested properly.",
            "When an integration problem came up, I raised it early so we could adjust.",
            "We shipped on time, and the remaining features followed two weeks later.",
        ]
        }
    }

    private static func meeting(_ tone: ResponseTone) -> [String] {
        switch tone {
        case .formal: [
            "The launch remains on schedule for the fifteenth.",
            "Testing is complete for the core features, and the remaining defects are minor.",
            "The one open risk is the partner integration, which we are reviewing on Thursday.",
            "Should that review raise concerns, we would move the partner feature to a follow-up release.",
            "I will circulate a written status after Thursday's review.",
        ]
        case .casual: [
            "Yep, we're still on track for the fifteenth.",
            "Testing's done on the main features, and what's left is small stuff.",
            "The one thing I'm watching is the partner integration; we look at it Thursday.",
            "If that's shaky, we'll just ship it in a follow-up.",
            "I'll send a quick note after Thursday so everyone's in the loop.",
        ]
        case .technical: [
            "We're on track for the fifteenth; the release branch is cut.",
            "All core test suites pass, with three low-severity bugs left open.",
            "The risk is the partner API: their sandbox still returns intermittent timeouts.",
            "If it isn't stable by Thursday, we'll ship behind a feature flag and enable it later.",
            "I'll post the test report and the go/no-go decision after Thursday.",
        ]
        case .executive: [
            "We're on track for the fifteenth.",
            "Core features are done; nothing left blocks the launch.",
            "One risk: the partner integration, which we decide on Thursday.",
            "Worst case, that feature ships a week later with no impact on the launch date.",
            "You'll get a one-line go/no-go after Thursday.",
        ]
        case .balanced: [
            "We're on track for the fifteenth.",
            "Testing is done on the core features, and only minor bugs are left.",
            "The open risk is the partner integration, which we review on Thursday.",
            "If it isn't ready, we'll release it shortly after the launch.",
            "I'll share an update after Thursday's review.",
        ]
        }
    }
}
