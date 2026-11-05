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

/// The remaining answer choices, shown together under the preview.
struct AnswerPreferencesSettings: View {
    @Binding var profile: UserProfile

    private var remembersConversation: Binding<Bool> {
        Binding(get: { profile.answerContextScope == "Conversation" },
                set: { profile.answerContextScope = $0 ? "Conversation" : "Current question" })
    }

    /// "Natural tone" is the existing `Conversational` delivery: short, natural
    /// sentences with contractions. Off falls back to `Follow tone`.
    private var spokenStyle: Binding<Bool> {
        Binding(get: { profile.answerDelivery == "Conversational" },
                set: { profile.answerDelivery = $0 ? "Conversational" : "Follow tone" })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ToggleSettingRow(
                title: "Natural tone",
                detail: "Everyday, relaxed wording, the way you'd really say it in a meeting. Less scripted.",
                isOn: spokenStyle
            )

            ToggleSettingRow(
                title: "Remember this conversation",
                detail: "Uses earlier questions and pinned turns. Your profile and screen stay available when off.",
                isOn: remembersConversation
            )

            SettingRow(
                title: "Missing personal details",
                detail: profile.answerMissingDetails == "Ask me first"
                    ? "Asks you before drafting a personal answer."
                    : "Leaves a short prompt for you to fill in."
            ) {
                PillPicker(options: ["Editable cues", "Ask me first"],
                           selection: $profile.answerMissingDetails,
                           title: { $0 == "Editable cues" ? "Leave fill-in prompts" : $0 },
                           accessibilityName: "Missing personal details")
            }

            if profile.meetingType != .clientCall {
                ToggleSettingRow(
                    title: "Bullet lists in full answers",
                    detail: profile.answerFormat == "Talking points" ? "Key points are always a list." : nil,
                    isOn: $profile.useBulletPoints
                )
                .disabled(profile.answerFormat == "Talking points")
                .opacity(profile.answerFormat == "Talking points" ? 0.5 : 1)
            }
        }
        // Retired settings. Anyone who had "Simple language" or the "Polished"
        // delivery on would otherwise keep a hidden setting with no switch.
        .onAppear {
            if profile.simpleLanguage { profile.simpleLanguage = false }
            if profile.answerDelivery == "Polished" { profile.answerDelivery = "Follow tone" }
        }
    }
}
