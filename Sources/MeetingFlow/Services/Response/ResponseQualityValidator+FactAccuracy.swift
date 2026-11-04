import MeetingFlowCore

extension ResponseQualityValidator {
    /// Rejects a figure the user claims that their resume and notes don't state.
    /// Job descriptions describe the target role, not the candidate, so they
    /// must never become a source of personal claims.
    public static func hasProfileFactConflict(
        responseText: String,
        question: String,
        profile: UserProfile,
        meetingText: String = ""
    ) -> Bool {
        MeetingFlowCore.answerHasFactConflict(input: .init(
            text: responseText, question: question, profile: profile.toRust(), meetingText: meetingText))
    }
}
