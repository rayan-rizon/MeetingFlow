import SwiftUI

struct AnswerFormatPicker: View {
    @Binding var selection: String
    var body: some View {
        SettingRow(title: "Format") {
            PillSegmented(options: ["Full answer", "Talking points"],
                          selection: $selection,
                          title: { $0 == "Talking points" ? "Key points" : $0 },
                          accessibilityName: "Answer format")
                .frame(width: 230)
        }
    }
}

/// The remaining answer choice, shown under the preview. Natural speech is now the
/// Tone picker's "Natural"; bullets follow the Format; missing personal details are
/// always fill-in cues (an input request mid-meeting stalled the answer), and Quick
/// facts fill them before the meeting. Conversation memory stays per profile, since
/// one person keeps separate profiles for separate clients and meetings.
struct AnswerPreferencesSettings: View {
    @Binding var profile: UserProfile

    private var remembersConversation: Binding<Bool> {
        Binding(get: { profile.answerContextScope == "Conversation" },
                set: { profile.answerContextScope = $0 ? "Conversation" : "Current question" })
    }

    var body: some View {
        ToggleSettingRow(
            title: "Remember this conversation",
            detail: "Uses earlier questions and pinned turns. Your profile and screen stay available when off.",
            isOn: remembersConversation
        )
        // Retired settings. Their switches are gone, so fold old values into the
        // remaining controls instead of leaving hidden state behind.
        // A profile synced in from an older app version is folded here too.
        .onAppear {
            let retired = profile.retiringAnswerSwitches
            if retired != profile { profile = retired }
        }
    }
}
