import Foundation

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
    public static let pauseChoices: [Double] = [2, 3, 5]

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

/// Pure decisions behind `ReplyMode`, kept free of UI and services so they can
/// be tested directly and mirrored exactly on Windows.
public enum ReplyModePolicy {
    /// Shorter turns are acknowledgements ("okay", "got it, thanks") that no
    /// mode should answer on its own.
    public static let minimumWordsForEverything = 3
    /// A skipped turn must carry some content before a pause answers it.
    public static let minimumWordsForPauseAnswer = 4

    /// Whether finished speech may start an answer without the user asking.
    public static func answersAutomatically(_ mode: ReplyMode) -> Bool {
        mode != .onRequest
    }

    /// "Everything they say" answers the other person's finished turn without
    /// asking the question router first.
    public static func bypassesRouting(_ mode: ReplyMode, speaker: SpeakerLabel, source: TranscriptSource, words: Int) -> Bool {
        mode == .everything && speaker == .interviewer && source != .microphoneOnly && words >= minimumWordsForEverything
    }

    /// Speculative answers from live partials cost credits; with nothing
    /// answered automatically there is nothing to speed up.
    public static func allowsSpeculation(_ mode: ReplyMode) -> Bool {
        mode != .onRequest
    }

    /// A turn the router skipped can still be answered once the other person
    /// goes quiet ("Answer after a pause").
    public static func waitsForPause(_ mode: ReplyMode, enabled: Bool, speaker: SpeakerLabel, words: Int) -> Bool {
        mode == .questions && enabled && speaker == .interviewer && words >= minimumWordsForPauseAnswer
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
        guard let latest, latest.speaker == .interviewer, !someoneSpeaking, !isGenerating else { return false }
        return latest.id == skippedID || latest.text.contains(skippedText)
    }

    /// What the overlay says about a turn that got no answer.
    public static func skippedNotice(isWaitingForMore: Bool, pauseSeconds: Double?) -> String {
        if isWaitingForMore { return "Waiting for them to finish the question…" }
        if let pauseSeconds {
            return "Not a question. Answering in \(Int(pauseSeconds))s if they stay quiet."
        }
        return "Not a question, so no answer. Press Answer now if you want one."
    }
}
