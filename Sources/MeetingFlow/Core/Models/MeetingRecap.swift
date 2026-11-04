import Foundation
import MeetingFlowCore

public struct MeetingActionReview: Codable, Equatable, Sendable {
    public var text: String
    public var owner: String
    public var due: String
    public var completed: Bool = false
}

public struct MeetingRecapEntry: Codable, Equatable, Sendable, Identifiable {
    public var text: String
    public var source: Int
    public var quote: String
    public var owner: String?
    public var due: String?
    public var seconds: Double?
    public var sourceID: String? = nil
    public var review: MeetingActionReview? = nil
    public var id: String { "\(sourceID ?? String(source)):\(quote):\(text)" }
    public var reviewedText: String { review?.text ?? text }
    public var reviewedOwner: String { displayValue(review?.owner ?? owner, fallback: "Not assigned") }
    public var reviewedDue: String { displayValue(review?.due ?? due, fallback: "Not specified") }
    private func displayValue(_ value: String?, fallback: String) -> String {
        let clean = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.isEmpty ? fallback : clean
    }
    public var timeLabel: String {
        let value = max(0, Int(seconds ?? 0))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// Every generated item keeps an exact quote from a captured human turn.
/// No AI answers are accepted as evidence for a real commitment.
public struct MeetingRecap: Codable, Equatable, Sendable {
    /// A short name for the meeting, shown as its title in history. A label,
    /// not a claim, so it carries no evidence; length-capped on parse.
    public var title: String? = nil
    public var summary: [MeetingRecapEntry]
    public var decisions: [MeetingRecapEntry]
    public var actions: [MeetingRecapEntry]
    public var openQuestions: [MeetingRecapEntry]
    public var isPartial: Bool?
    public var omittedItemCount: Int?
    public var followUpDraft: String? = nil
    /// Local provenance, overwritten after parsing; never trusted from AI JSON.
    public var sourceFingerprint: String? = nil
    public var generatedAt: Date? = nil
    public var reviewedActionCount: Int { actions.filter { $0.review != nil }.count }
    public var completedActionCount: Int { actions.filter { $0.review?.completed == true }.count }

    public func needsUpdate(for turns: [ConversationTurn]) -> Bool {
        sourceFingerprint != MeetingRecapBuilder.sourceFingerprint(turns)
    }

    /// Wording may change on regeneration. Keep reviews attached to unique evidence.
    public func preservingReviews(from previous: MeetingRecap?) -> MeetingRecap {
        guard let previous else { return self }
        var result = self
        let reviewed = previous.actions.filter { $0.review != nil }
        var used = Set<String>()
        result.actions = actions.map { item in
            let anchored = reviewed.filter { $0.sourceID != nil && $0.sourceID == item.sourceID && $0.quote == item.quote }
            let uniqueAnchor = anchored.count == 1 && actions.filter { $0.sourceID == item.sourceID && $0.quote == item.quote }.count == 1
            guard let old = reviewed.first(where: { $0.id == item.id }) ?? (uniqueAnchor ? anchored.first : nil),
                  used.insert(old.id).inserted else { return item }
            var copy = item
            copy.review = old.review
            return copy
        }
        result.actions += reviewed.filter { !used.contains($0.id) }
        result.followUpDraft = previous.followUpDraft
        return result
    }

    /// Local draft: no extra AI request, no extra credits, never sends anything.
    public var suggestedFollowUp: String {
        var lines = ["Hi everyone,", "", "Here is the meeting follow-up for review."]
        if !decisions.isEmpty { lines += ["", "Decisions:"] + decisions.map { "• " + $0.text } }
        let reviewed = actions.filter { $0.review != nil }
        if !reviewed.isEmpty { lines += ["", "Action items:"] + reviewed.map { "• \($0.reviewedText) — \($0.reviewedOwner); due: \($0.reviewedDue)\($0.review?.completed == true ? " [Completed]" : "")" } }
        if !openQuestions.isEmpty { lines += ["", "Open questions:"] + openQuestions.map { "• " + $0.text } }
        lines += ["", "Please reply with any corrections."]
        return lines.joined(separator: "\n")
    }

    public var hasContent: Bool { !sections.allSatisfy { $0.1.isEmpty } }
    public var sections: [(String, [MeetingRecapEntry])] {
        [("Summary", summary), ("Decisions", decisions), ("Action items", actions), ("Open questions", openQuestions)]
    }

    public var plainText: String {
        let contextNote = isPartial == true ? "Based on captured excerpts; review the full transcript for other commitments.\n\n" : ""
        return contextNote + sections.map { title, items in
            ([title] + (items.isEmpty ? ["None captured."] : items.map { item in
                var line = "• \(item.reviewedText)"
                if title == "Action items" {
                    line += "\n  Owner: \(item.reviewedOwner) · Due: \(item.reviewedDue)\(item.review?.completed == true ? " · Completed" : "")"
                }
                return line + "\n  \(item.timeLabel) · “\(item.quote)”"
            })).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

/// The recap's prompt and checks live in the shared core
/// (`meeting_recap.rs`), which Windows calls too; this adapts the app's turns
/// and builds the app's recap model from what the core kept.
public enum MeetingRecapBuilder {
    public static func sourceFingerprint(_ turns: [ConversationTurn]) -> String {
        MeetingFlowCore.meetingRecapFingerprint(turns: recapTurns(turns))
    }

    /// The recap prompt. Short meetings go in whole; long ones keep the opening
    /// and the close and sample the middle evenly.
    public static func prompt(turns: [ConversationTurn], language: String) -> String {
        MeetingFlowCore.meetingRecapPrompt(turns: recapTurns(turns), language: language)
    }

    public static func parse(_ text: String, turns: [ConversationTurn], startedAt: Date) throws -> MeetingRecap {
        let parsed = try MeetingFlowCore.parseMeetingRecap(
            text: text, turns: recapTurns(turns), startedAtS: startedAt.timeIntervalSinceReferenceDate
        )
        // Reviews and the follow-up draft are the user's; nothing generated sets them.
        var recap = MeetingRecap(
            summary: parsed.summary.map(entry), decisions: parsed.decisions.map(entry),
            actions: parsed.actions.map(entry), openQuestions: parsed.openQuestions.map(entry),
            isPartial: parsed.isPartial, omittedItemCount: Int(parsed.omittedItemCount)
        )
        recap.title = parsed.title
        recap.sourceFingerprint = parsed.sourceFingerprint
        recap.generatedAt = Date()
        return recap
    }

    private static func recapTurns(_ turns: [ConversationTurn]) -> [RecapTurn] {
        turns.map {
            RecapTurn(
                id: $0.id.uuidString, text: $0.text, speaker: $0.speaker.rawValue,
                displaySpeaker: $0.displaySpeaker, timeS: $0.timestamp.timeIntervalSinceReferenceDate
            )
        }
    }

    private static func entry(_ item: RecapEntry) -> MeetingRecapEntry {
        MeetingRecapEntry(
            text: item.text, source: Int(item.source), quote: item.quote, owner: item.owner,
            due: item.due, seconds: item.seconds, sourceID: item.sourceId
        )
    }
}
