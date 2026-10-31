import Foundation

/// Starting a meeting from a calendar event: put what the event tells us on
/// the active profile, then open the same start check as the Start button.
@MainActor
enum CalendarMeetingStarter {
    /// The profile the event would produce, without saving it.
    static func profile(applying prefill: CalendarMeetingPrefill, to profile: UserProfile) -> UserProfile {
        var updated = profile
        if let type = prefill.meetingType { updated.meetingType = type }
        if updated.meetingType == .interview {
            // An interview's Target Company is the one field the user fills in for it.
            if let company = prefill.companyName { updated.companyName = company }
        } else {
            // Outside interviews the meeting-context block holds what is true of this
            // meeting. The company goes there, not into `companyName`: that field is
            // only shown for interviews, so a value left in it would reach the next
            // meeting's prompt, and the next interview's, where nobody can see it.
            // An event with no outside company clears the last one for the same reason;
            // an interview keeps its résumé and job post.
            let before = updated.meetingContext ?? MeetingContext()
            var context = before
            context.setOtherPartyCompany(prefill.companyName)
            if let agenda = prefill.agenda { context.agenda = agenda }
            if context != before { updated.meetingContext = context }
        }
        return updated
    }

    static func start(_ meeting: CalendarMeeting) {
        // Never swap the profile under a meeting that is already being answered.
        guard !STTService.shared.isListening else { return }
        let profiles = ProfileManager.shared
        // A half-typed edit would otherwise be overwritten by the saved copy.
        profiles.flushPendingSave()
        // Filling the profile from the event is smart prep, for paid plans; a free
        // plan still starts the meeting, with the profile as it is.
        let subscription = SubscriptionService.shared
        if CalendarSmartPrep.isUnlocked(planId: subscription.planId, hasLoadedPlan: subscription.hasLoadedInitialData) {
            let type = CalendarMeetingTypeResolver.shared.type(for: meeting)
            let updated = profile(applying: CalendarMeetingHeuristics.prefill(for: meeting, type: type), to: profiles.activeProfile)
            if updated != profiles.activeProfile { profiles.saveProfile(updated) }
        }
        NotificationCenter.default.post(name: .startMeetingRequested, object: nil)
    }
}
