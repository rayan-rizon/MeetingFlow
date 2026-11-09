import AppKit
import Foundation

/// "Resume" on a saved meeting: put its notes on the active profile as the last
/// meeting, then open the same start check as the Start button.
@MainActor
enum MeetingResumeStarter {
    static func profile(resuming session: InterviewSession, applying profile: UserProfile) -> UserProfile {
        let recap = session.report?.recap
        let note = MeetingResume.note(
            date: session.date,
            title: recap?.title,
            summary: recap?.summary.map(\.reviewedText) ?? []
        )
        // Sessions saved before the type was recorded were interviews.
        return MeetingResume.profile(meetingType: session.report?.meetingType ?? .interview, note: note, applying: profile)
    }

    private static func note(for session: InterviewSession) -> String? {
        let recap = session.report?.recap
        return MeetingResume.note(date: session.date, title: recap?.title, summary: recap?.summary.map(\.reviewedText) ?? [])
    }

    /// "Start Again": a new meeting with the same kind and company, and this one's notes as
    /// context. No transcript is carried over and nothing is saved back into this meeting.
    static func startAgain(_ session: InterviewSession) {
        guard !STTService.shared.isListening else { return }
        let profiles = ProfileManager.shared
        profiles.flushPendingSave()
        let updated = MeetingResume.profile(
            startingAgainWith: session.report?.meetingType ?? .interview,
            company: session.company,
            note: note(for: session),
            applying: profiles.activeProfile
        )
        if updated != profiles.activeProfile { profiles.saveProfile(updated) }
        ResponseManager.shared.cancelPendingResume()
        beginMeeting()
    }

    static func start(_ session: InterviewSession) {
        // Never swap the profile under a meeting that is already being answered.
        guard !STTService.shared.isListening else { return }
        let profiles = ProfileManager.shared
        // A half-typed edit would otherwise be overwritten by the saved copy.
        profiles.flushPendingSave()
        let updated = profile(resuming: session, applying: profiles.activeProfile)
        if updated != profiles.activeProfile { profiles.saveProfile(updated) }
        // The meeting that starts next shows this one's transcript and saves back into it.
        ResponseManager.shared.queueResume(of: session)
        beginMeeting()
    }

    /// Settings is open while this runs, and while it is, the overlay (where the start check
    /// opens) is switched off and behind it, so the request looked like nothing happened.
    /// Closing Settings hands the overlay back; the request follows once it is interactive again.
    private static func beginMeeting() {
        let settings = NSApp.windows.filter { $0 is SettingsWindow && $0.isVisible }
        settings.forEach { $0.close() }
        let delay: Duration = settings.isEmpty ? .zero : .milliseconds(350)
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            NotificationCenter.default.post(name: .startMeetingRequested, object: nil)
        }
    }
}
