import Foundation
import MeetingFlowCore

/// When the assistant answers on its own during a meeting.
///
/// The app used to have one behaviour, answering what its routing judged to be
/// a question. Anything else (a greeting, a statement, a question buried in a
/// long monologue) was skipped silently, and the only recovery was an "Ask AI"
/// button whose purpose the panel had to explain in a sentence.
public enum ReplyMode: String, CaseIterable, Identifiable, Sendable {
    /// Answer what the other person asks; skip greetings and small talk.
    case questions
    /// Answer every time the other person finishes speaking.
    case everything
    /// Never answer on its own; the user asks with Answer now or ⌥⌘↩.
    case onRequest

    public var id: String { rawValue }

    public static let defaultsKey = "replyMode"
    public static let answerAfterPauseKey = "answerAfterPause"
    public static let pauseSecondsKey = "answerPauseSeconds"
    public static let pauseChoices: [Double] = MeetingFlowCore.autoReplyPauseChoices()

    public static var current: ReplyMode {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(ReplyMode.init(rawValue:)) ?? .questions
    }

    public var title: String {
        switch self {
        case .questions: "Questions only"
        case .everything: "Everything they say"
        case .onRequest: "Only when I ask"
        }
    }

    public var detail: String {
        switch self {
        case .questions: "Answers when the other person asks something. Greetings and small talk are skipped."
        case .everything: "Answers every time the other person finishes speaking, question or not."
        case .onRequest: "Nothing is answered on its own. Press Answer now or \(MeetingShortcut.answerNowLabel) when you want one."
        }
    }

    /// The short form for the overlay's menu: "Answers: Questions only".
    public var menuTitle: String { "Answers: \(title)" }
}

/// Pure decisions behind `ReplyMode`. The rules live in the shared core
/// (`reply_mode.rs`), which Windows calls too; this only adapts the app's types.
public enum ReplyModePolicy {
    private static func core(_ mode: ReplyMode) -> AutoReplyMode {
        switch mode {
        case .questions: .questions
        case .everything: .everything
        case .onRequest: .onRequest
        }
    }

    /// Whether finished speech may start an answer without the user asking.
    public static func answersAutomatically(_ mode: ReplyMode) -> Bool {
        MeetingFlowCore.autoReplyAnswersAutomatically(mode: core(mode))
    }

    /// "Everything they say" answers the other person's finished turn without
    /// asking the question router first.
    public static func bypassesRouting(_ mode: ReplyMode, speaker: SpeakerLabel, source: TranscriptSource, words: Int) -> Bool {
        MeetingFlowCore.autoReplyBypassesRouting(
            mode: core(mode), isOtherSpeaker: speaker == .interviewer,
            isMicrophoneOnly: source == .microphoneOnly, words: UInt32(clamping: max(0, words))
        )
    }

    /// Speculative answers from live partials cost credits; with nothing
    /// answered automatically there is nothing to speed up.
    public static func allowsSpeculation(_ mode: ReplyMode) -> Bool {
        MeetingFlowCore.autoReplyAllowsSpeculation(mode: core(mode))
    }

    /// A turn the router skipped can still be answered once the other person
    /// goes quiet ("Answer after a pause").
    public static func waitsForPause(_ mode: ReplyMode, enabled: Bool, speaker: SpeakerLabel, words: Int) -> Bool {
        MeetingFlowCore.autoReplyWaitsForPause(
            mode: core(mode), enabled: enabled, isOtherSpeaker: speaker == .interviewer,
            words: UInt32(clamping: max(0, words))
        )
    }

    /// At the end of the pause: answer only if the skipped speech is still the
    /// latest thing anyone said, nobody is speaking, and no answer is under way.
    /// A follow-on sentence merged into the same turn keeps that turn's id and
    /// contains the skipped words, so it still counts (and is answered whole).
    public static func pauseAnswerStillValid(
        skippedID: UUID, skippedText: String,
        latest: (id: UUID, text: String, speaker: SpeakerLabel)?,
        someoneSpeaking: Bool, isGenerating: Bool
    ) -> Bool {
        MeetingFlowCore.autoReplyPauseAnswerStillValid(
            skippedId: skippedID.uuidString, skippedText: skippedText,
            latest: latest.map {
                AutoReplyLatestTurn(id: $0.id.uuidString, text: $0.text, isOtherSpeaker: $0.speaker == .interviewer)
            },
            someoneSpeaking: someoneSpeaking, isGenerating: isGenerating
        )
    }

    /// What the overlay says about a turn that got no answer.
    public static func skippedNotice(isWaitingForMore: Bool, pauseSeconds: Double?) -> String {
        MeetingFlowCore.autoReplySkippedNotice(isWaitingForMore: isWaitingForMore, pauseSeconds: pauseSeconds)
    }
}
