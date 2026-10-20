import Foundation
import MeetingFlowCore
import SwiftUI

// MARK: - ScreenKind

/// What kind of surface the user shared.
///
/// The capture pipeline used to ask one question — "is there code here?" — which
/// is the right question in an interview and the wrong one in a design review, a
/// pipeline review, or an incident call. The kind is what lets the panel show a
/// spreadsheet as numbers and a stack trace as a fault instead of showing both
/// as "no coding problem detected".
public enum ScreenKind: String, Codable, Sendable, CaseIterable {
    case code
    case slide
    case data
    case chart
    case diagram
    case report
    case document
    case design
    case dashboard
    case diagnostic
    case other

    public var displayName: String {
        MeetingFlowCore.screenKindDisplayName(kind: toRust())
    }

    public var icon: String {
        MeetingFlowCore.screenKindIconName(kind: toRust())
    }

    /// The colour this kind of screen is presented in.
    ///
    /// Every capture used to render in the same cyan, so a stack trace and a
    /// revenue slide looked identical until you read the label. Giving each kind
    /// its own hue makes the panel legible at a glance mid-meeting, which is the
    /// only moment it gets looked at.
    public var accent: Color {
        switch self {
        case .code:       return Color(red: 0.47, green: 0.44, blue: 0.96)  // indigo
        case .slide:      return Color(red: 0.29, green: 0.56, blue: 0.98)  // blue
        case .data:       return Color(red: 0.16, green: 0.76, blue: 0.80)  // teal
        case .chart:      return Color(red: 0.98, green: 0.69, blue: 0.20)  // amber
        case .diagram:    return Color(red: 0.62, green: 0.48, blue: 0.98)  // violet
        case .report:     return Color(red: 0.40, green: 0.78, blue: 0.38)  // green
        case .document:   return Color(red: 0.36, green: 0.68, blue: 0.92)  // azure
        case .design:     return Color(red: 0.93, green: 0.44, blue: 0.72)  // pink
        case .dashboard:  return Color(red: 0.24, green: 0.80, blue: 0.55)  // mint
        case .diagnostic: return .brandOrange
        case .other:      return Color(red: 0.60, green: 0.63, blue: 0.70)  // slate
        }
    }

    /// Two-stop gradient for the kind glyph, so the badge reads as a lit object
    /// rather than a flat tinted square.
    public var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accent, accent.opacity(0.62)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - ScreenAnalysis

/// Everything one vision call returns about a shared window.
public struct ScreenAnalysis: Sendable {
    public let kind: ScreenKind
    /// One line: what the screen is saying, not what it is.
    public let headline: String
    /// The specific facts on screen — numbers, names, dates.
    public let keyPoints: [String]
    /// A question worth asking about this screen. Empty when there isn't one.
    public let ask: String
    /// The risk or gap. Empty when nothing stands out.
    public let watchOut: String
    /// One sentence the user could say out loud about the screen right now.
    public var say: String = ""
    /// Compact prose form, fed to the conversation context the answer model reads.
    public let screenContext: String
    /// Code-path detail. Meaningful only when `kind == .code`.
    public let code: CodeAnalysisResult

    /// Whether the second, billable solution call is worth making.
    ///
    /// Delegated to the shared core so macOS and Windows cannot disagree about
    /// when money gets spent.
    public var warrantsSolutionCall: Bool {
        MeetingFlowCore.screenAnalysisWarrantsSolutionCall(analysis: toRust())
    }

    /// Whether the model actually read anything off the screen.
    public var hasInsight: Bool {
        MeetingFlowCore.screenAnalysisHasInsight(analysis: toRust())
    }
}

// MARK: - Core type conversions

extension ScreenKind {
    func toRust() -> MeetingFlowCore.ScreenKind {
        switch self {
        case .code:       return .code
        case .slide:      return .slide
        case .data:       return .data
        case .chart:      return .chart
        case .diagram:    return .diagram
        case .report:     return .report
        case .document:   return .document
        case .design:     return .design
        case .dashboard:  return .dashboard
        case .diagnostic: return .diagnostic
        case .other:      return .other
        }
    }
}

extension MeetingFlowCore.ScreenKind {
    func toSwift() -> ScreenKind {
        switch self {
        case .code:       return .code
        case .slide:      return .slide
        case .data:       return .data
        case .chart:      return .chart
        case .diagram:    return .diagram
        case .report:     return .report
        case .document:   return .document
        case .design:     return .design
        case .dashboard:  return .dashboard
        case .diagnostic: return .diagnostic
        case .other:      return .other
        }
    }
}

extension ScreenAnalysis {
    func toRust() -> MeetingFlowCore.ScreenAnalysis {
        MeetingFlowCore.ScreenAnalysis(
            kind: kind.toRust(),
            headline: headline,
            keyPoints: keyPoints,
            ask: ask,
            watchOut: watchOut,
            say: say,
            screenContext: screenContext,
            code: code.toRust()
        )
    }
}

extension MeetingFlowCore.ScreenAnalysis {
    func toSwift() -> ScreenAnalysis {
        ScreenAnalysis(
            kind: kind.toSwift(),
            headline: headline,
            keyPoints: keyPoints,
            ask: ask,
            watchOut: watchOut,
            say: say,
            screenContext: screenContext,
            code: code.toSwift()
        )
    }
}
