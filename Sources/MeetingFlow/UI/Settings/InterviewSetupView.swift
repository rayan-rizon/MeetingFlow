import SwiftUI
import UniformTypeIdentifiers
import PDFKit

public struct InterviewSetupView: View {
    @FocusState private var companyFocused: Bool
    @FocusState private var focusedCompact: String?
    @ObservedObject private var profileManager = ProfileManager.shared

    @State private var isParsing = false
    @State private var parseTask: Task<Void, Never>?
    @State private var parseOperationID = UUID()
    @State private var importContext: ProfileMutationContext?
    @State private var parseError: String? = nil
    @State private var isFileImporterPresented = false
    @State private var parseConfirmation: String? = nil

    // Language Settings (from AppStorage)
    @AppStorage("onboardingMeetingAudioLanguage") private var meetingAudioLanguage: String = "English"
    // Read here so the language-support notes follow the engine the meeting will
    // actually use when the user changes it in Audio & Models.
    @AppStorage("transcriptionRoutingMode") private var routingModeRaw: String = TranscriptionRoutingMode.defaultMode.rawValue
    @AppStorage("transcriptionEngine") private var selectedEngineRaw: String = TranscriptionEngine.defaultEngine.rawValue
    /// Shared with the capture panel's language menu (CodeVerifier.isEnabled).
    @AppStorage(CodeVerifier.defaultsKey) private var runsCodeExamples = true
    @AppStorage(CodingSupport.defaultsKey) private var codingSupport = true
    /// Default language for solutions; "auto" follows the screen. Shared with the panel's language menu.
    @AppStorage(CodingLanguagePreference.defaultsKey) private var codingLanguage = CodingLanguagePreference.auto

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProfileHeaderView()
                .settingsSectionEntrance(order: 0)

            SettingsPageSections(spacing: 18) {

                ModernSettingsSection("Conversation", icon: "bubble.left.and.bubble.right") {
                    HStack {
                        label("Meeting Type")
                        Spacer()
                        PillPicker(options: MeetingType.allCases, selection: profileBinding(\.meetingType),
                                   title: { $0.displayName }, accessibilityName: "Meeting Type")
                    }
                }

                // --- SECTION 1: YOUR PROFILE (every mode: answers know who you are) ---
                    ModernSettingsSection("Smart Profile Fill", icon: "wand.and.stars") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Paste your résumé or LinkedIn profile. Answers in every meeting type draw on it when you're asked about your experience, and Parse fills in your role below.")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.settingsSecondary)
                                .lineSpacing(2)

                            fieldEditor(
                                text: profileBinding(\.resumeText),
                                // Short on purpose: the line above this section
                                // already explains what to paste and why.
                                placeholder: "Paste text here…",
                                minHeight: 72,
                                maxHeight: 280
                            )

                            if let error = parseError {
                                Text(error)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.statusDanger)
                            } else if let parseConfirmation {
                                Label(parseConfirmation, systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.statusSuccess)
                                    .transition(.opacity)
                            }

                            // What parsing filled in. These were invisible: the
                            // answers used them, but nothing showed or let you
                            // correct them.
                            VStack(alignment: .leading, spacing: 6) {
                                Text("The assistant answers as")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.settingsSecondary)
                                HStack(spacing: 8) {
                                    compactField("Role", text: profileBinding(\.role), placeholder: "e.g. iOS Engineer")
                                    compactField("Level", text: profileBinding(\.experienceLevel), placeholder: "e.g. Senior")
                                    compactField("Industry", text: profileBinding(\.industry), placeholder: "e.g. Fintech")
                                }
                            }
                            .padding(.top, 2)

                            HStack {
                                if !canParseResume && !isParsing {
                                    Text("Paste or upload a résumé to autofill.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.settingsSecondary)
                                }
                                Spacer()

                                Button(action: {
                                    importContext = currentMutationContext
                                    isFileImporterPresented = true
                                }) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.badge.plus")
                                        Text("Upload Resume")
                                    }
                                }
                                .buttonStyle(.pill)
                                .disabled(isParsing)

                                Button(action: {
                                    parseRawText()
                                }) {
                                    HStack(spacing: 8) {
                                        if isParsing {
                                            ProgressView()
                                                .controlSize(.small)
                                                .padding(.trailing, 4)
                                            Text("Parsing...")
                                        } else {
                                            Image(systemName: "wand.and.stars")
                                            Text("Parse & Autofill")
                                        }
                                    }
                                }
                                .buttonStyle(.pillProminent)
                                .accessibilityLabel("Parse and autofill profile")
                                .disabled(isParsing || profileManager.activeProfile.resumeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }

                // --- QUICK FACTS (every mode): filled before the meeting so answers
                // need no «your …» cue and nothing is typed while someone is talking.
                ModernSettingsSection("Quick facts", icon: "person.text.rectangle") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Answers use these exactly. Anything left empty becomes a short fill-in cue you can say in your own words.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.settingsSecondary)
                        HStack(spacing: 8) {
                            compactField("Name", text: quickFactBinding(\.name), placeholder: "e.g. Jordan Miller")
                            compactField("Current job & employer", text: quickFactBinding(\.currentRole), placeholder: "e.g. Analyst at Acme")
                            compactField("Location", text: quickFactBinding(\.location), placeholder: "e.g. Austin, TX")
                        }
                        HStack(spacing: 8) {
                            compactField("Notice period", text: quickFactBinding(\.noticePeriod), placeholder: "e.g. 30 days")
                            compactField("Salary expectation", text: quickFactBinding(\.salaryExpectation), placeholder: "e.g. $70k")
                            compactField("Interests", text: quickFactBinding(\.interests), placeholder: "e.g. hiking, chess")
                        }
                    }
                }

                if profileManager.activeProfile.meetingType == .interview {
                    // --- SECTION 2: TARGET JOB (interview only) ---
                    ModernSettingsSection("Target Job Details", icon: "briefcase.fill") {
                        VStack(alignment: .leading, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                label("Company Name")
                                TextField("e.g. Google, Apple...", text: profileBinding(\.companyName))
                                    .textFieldStyle(.plain)
                                    .font(PillChrome.labelFont)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .focused($companyFocused)
                                    .fieldChrome(Capsule(), isFocused: companyFocused)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                label("Job Description")
                                fieldEditor(
                                    text: profileBinding(\.jobDescription),
                                    placeholder: "Paste the job post, or a few lines about the role…",
                                    minHeight: 60
                                )
                            }


                        }
                    }

                } else {
                    meetingContextSection
                }

                ReferenceDocumentsSection()

                // --- SECTION 3: AI BEHAVIOR ---
                ModernSettingsSection("Answer style", icon: "sparkles") {
                    VStack(alignment: .leading, spacing: 16) {
                        AnswerFormatPicker(selection: profileBinding(\.answerFormat))

                        SettingRow(title: "Tone") {
                            PillPicker(
                                options: ResponseTone.pickerOrder,
                                selection: profileBinding(\.tone),
                                title: { $0.displayName },
                                accessibilityName: "Response Tone"
                            )
                        }

                        SettingRow(title: "Length") {
                            PillPicker(
                                options: ResponseLength.allCases,
                                selection: profileBinding(\.length),
                                title: { $0.displayName },
                                accessibilityName: "Response Length"
                            )
                        }

                        ResponseStylePreview(profile: profileManager.activeProfile)
                        AnswerPreferencesSettings(profile: Binding(
                            get: { profileManager.activeProfile },
                            set: { profileManager.debouncedSaveProfile($0) }
                        ))


                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Extra instructions")
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                // Only appears once there is something to count.
                                if !profileManager.activeProfile.extraContext.isEmpty {
                                    Text("\(profileManager.activeProfile.extraContext.count) / 2,000")
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(Color.settingsSecondary)
                                        .transition(.opacity)
                                }
                            }
                            fieldEditor(
                                text: profileBinding(\.extraContext),
                                placeholder: "Anything else the assistant should know…",
                                minHeight: 60
                            )
                        }
                    }
                }

                // --- CODING (interviews only: other meetings never solve code) ---
                if profileManager.activeProfile.meetingType == .interview {
                    ModernSettingsSection("Coding", icon: "chevron.left.forwardslash.chevron.right") {
                        VStack(alignment: .leading, spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    label("Solve coding problems")
                                    Spacer()
                                    Toggle("", isOn: $codingSupport)
                                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Color.brandOrange)
                                        .accessibilityLabel("Solve coding problems")
                                }
                                Text("When a captured screen is a coding problem, write the solution. Off: the screen is only read.")
                                    .font(.system(size: 11)).foregroundStyle(Color.settingsSecondary)
                            }
                            if codingSupport {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        label("Language")
                                        Spacer()
                                        PillPicker(
                                            options: [CodingLanguagePreference.auto] + CodingLanguagePreference.choices,
                                            selection: $codingLanguage,
                                            title: { $0 == CodingLanguagePreference.auto ? "Match the screen" : $0 },
                                            accessibilityName: "Solution language"
                                        )
                                    }
                                    Text("Used unless the problem asks for a specific language.")
                                        .font(.system(size: 11)).foregroundStyle(Color.settingsSecondary)
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        label("Run code to check answers")
                                        Spacer()
                                        Toggle("", isOn: $runsCodeExamples)
                                            .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Color.brandOrange)
                                            .accessibilityLabel("Run code to check answers")
                                    }
                                    Text("Tests the solution on the problem's examples, so you know it works. Python and JavaScript only. Runs safely on this Mac.")
                                        .font(.system(size: 11)).foregroundStyle(Color.settingsSecondary)
                                }
                            }
                        }
                    }
                }

                // --- SECTION 4: LANGUAGE ---
                ModernSettingsSection("Language", icon: "globe") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                label("Answer Language")
                                Text("Default language for the AI's answers")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.settingsSecondary)
                            }
                            Spacer()
                            PillPicker(
                                options: SupportedLanguage.all.map(\.code),
                                selection: profileBinding(\.interviewLanguage),
                                title: { code in
                                    let name = SupportedLanguage.all.first { $0.code == code }?.displayName ?? code
                                    return code == "en" ? "\(name) (recommended)" : name
                                },
                                accessibilityName: "Output Language"
                            )
                        }
                        LanguageSupportNote(
                            level: .supported,
                            text: AnswerLanguageSupport.caption(
                                outputLanguageName: outputLanguageName,
                                followsQuestion: meetingAudioLanguageBinding.wrappedValue == WhisperModelResolver.automaticLanguageDisplayName
                            )
                        )

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                label("Meeting Audio Language")
                                Text("Choose Auto-detect when speakers may change languages")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.settingsSecondary)
                            }
                            Spacer()
                            PillPicker(
                                options: [WhisperModelResolver.automaticLanguageDisplayName]
                                    + SupportedLanguage.all.map(\.displayName),
                                selection: meetingAudioLanguageBinding,
                                title: audioLanguageTitle,
                                accessibilityName: "Meeting Audio Language",
                                isSelectable: isAudioLanguageSelectable
                            )
                        }
                        LanguageSupportNote(
                            level: audioSupport.level,
                            text: audioSupport.message
                        )
                    }
                }
            }
        }
        .onChange(of: profileManager.editGeneration) { _, _ in
            parseTask?.cancel()
            parseOperationID = UUID()
            importContext = nil
            isParsing = false
        }
        .onDisappear {
            parseTask?.cancel()
            parseOperationID = UUID()
            importContext = nil
            isParsing = false
            profileManager.flushPendingSave()
        }
        .onAppear {
            // Canonicalize the legacy onboarding value. The old display-only
            // suffix was persisted as data and did not match any Picker tag.
            if meetingAudioLanguage == "English (recommended)" {
                meetingAudioLanguage = "English"
            }
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.pdf, .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result: result)
        }
    }

    private var meetingContextSection: some View {
        let mode = profileManager.activeProfile.meetingType
        return ModernSettingsSection(mode.contextTitle, icon: "text.bubble") {
            VStack(alignment: .leading, spacing: 14) {
                contextField("Goal", \.goal, placeholder: mode.goalPlaceholder)
                contextField("Agenda / topics", \.agenda, placeholder: "What do you need to cover?")
                contextField("Reference facts", \.reference, placeholder: mode.referencePlaceholder)
                contextField("Constraints / commitments", \.boundaries, placeholder: "Budget, scope, deadlines and anything you cannot promise…")
                Text("Up to 400 characters per field. Interview résumé and job details are kept separately.")
                    .font(.system(size: 11)).foregroundStyle(Color.settingsSecondary)
            }
        }
    }

    private func contextField(_ title: String, _ key: WritableKeyPath<MeetingContext, String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(title)
            fieldEditor(text: Binding(get: {
                (profileManager.activeProfile.meetingContext ?? MeetingContext())[keyPath: key]
            }, set: { value in
                profileManager.flushPendingSave()
                var profile = profileManager.activeProfile
                var context = profile.meetingContext ?? MeetingContext()
                context[keyPath: key] = String(value.prefix(400))
                profile.meetingContext = context
                profileManager.saveProfile(profile)
            }), placeholder: placeholder, minHeight: 54)
            .accessibilityLabel(title)
        }
    }

    private var meetingAudioLanguageBinding: Binding<String> {
        Binding(
            get: {
                meetingAudioLanguage == "English (recommended)"
                    ? "English"
                    : meetingAudioLanguage
            },
            set: { meetingAudioLanguage = $0 }
        )
    }

    // MARK: - Language support

    private var routingMode: TranscriptionRoutingMode {
        TranscriptionRoutingMode(rawValue: routingModeRaw) ?? TranscriptionRoutingMode.defaultMode
    }

    private var selectedEngine: TranscriptionEngine {
        TranscriptionEngine(rawValue: selectedEngineRaw) ?? TranscriptionEngine.defaultEngine
    }

    private func languageCode(forAudioChoice choice: String) -> String {
        if choice == WhisperModelResolver.automaticLanguageDisplayName {
            return WhisperModelResolver.automaticLanguageCode
        }
        return SupportedLanguage.all.first { $0.displayName == choice }?.code ?? "en"
    }

    /// Judged on every audio lane the mode runs: in Smart Saver your own voice
    /// goes through Whisper on this Mac even though the other side is cloud.
    private var audioSupport: TranscriptionLanguageSupport.Summary {
        TranscriptionLanguageSupport.summary(
            routing: routingMode,
            selected: selectedEngine,
            languageCode: languageCode(forAudioChoice: meetingAudioLanguageBinding.wrappedValue)
        )
    }

    /// Languages the active setup cannot transcribe stay listed but grayed out,
    /// and say what to choose instead. The current selection is always
    /// selectable so the picker never traps a value that was valid when it was
    /// chosen.
    private func audioLevel(_ choice: String) -> TranscriptionLanguageSupport.Level {
        TranscriptionLanguageSupport.level(
            routing: routingMode,
            selected: selectedEngine,
            languageCode: languageCode(forAudioChoice: choice)
        )
    }

    private func isAudioLanguageSelectable(_ choice: String) -> Bool {
        choice == meetingAudioLanguageBinding.wrappedValue || audioLevel(choice).isSupported
    }

    private func audioLanguageTitle(_ choice: String) -> String {
        // The selected value stays plain: the pill is narrow and the note under
        // it already explains any problem.
        let code = languageCode(forAudioChoice: choice)
        let shown = code == "en" && choice == "English" ? "English (recommended)" : choice
        if choice == meetingAudioLanguageBinding.wrappedValue { return shown }
        return TranscriptionLanguageSupport.pickerTitle(
            shown,
            level: audioLevel(choice),
            needs: TranscriptionLanguageSupport.pickerSuggestion(routing: routingMode, selected: selectedEngine, languageCode: code)
        )
    }

    private var outputLanguageName: String {
        let code = profileManager.activeProfile.interviewLanguage
        return SupportedLanguage.all.first { $0.code == code }?.displayName ?? code
    }

    private var canParseResume: Bool {
        !isParsing && !profileManager.activeProfile.resumeText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }

    /// Field labels read in the primary colour. In secondary grey on the dark
    /// card they were fainter than the placeholder text under them.
    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.92))
    }

    private func quickFactBinding(_ key: WritableKeyPath<QuickFacts, String>) -> Binding<String> {
        Binding(get: { (profileManager.activeProfile.quickFacts ?? QuickFacts())[keyPath: key] },
                set: { value in
                    var profile = profileManager.activeProfile
                    var facts = profile.quickFacts ?? QuickFacts()
                    facts[keyPath: key] = String(value.prefix(QuickFacts.fieldLimit))
                    profile.quickFacts = facts == QuickFacts() ? nil : facts
                    profileManager.debouncedSaveProfile(profile)
                })
    }

    private func compactField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .focused($focusedCompact, equals: title)
                .fieldChrome(Capsule(), isFocused: focusedCompact == title)
                .accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity)
    }

    /// A multi-line field that grows with its content up to `maxHeight`, then
    /// scrolls. See `GrowingFieldEditor`.
    private func fieldEditor(
        text: Binding<String>,
        placeholder: String,
        minHeight: CGFloat,
        maxHeight: CGFloat = 240
    ) -> some View {
        GrowingFieldEditor(text: text, placeholder: placeholder,
                           minHeight: minHeight, maxHeight: maxHeight)
    }

    private func profileBinding<T>(_ keyPath: WritableKeyPath<UserProfile, T>) -> Binding<T> {
        Binding(
            get: { profileManager.activeProfile[keyPath: keyPath] },
            set: { newValue in
                var updatedProfile = profileManager.activeProfile
                updatedProfile[keyPath: keyPath] = newValue
                profileManager.debouncedSaveProfile(updatedProfile)
            }
        )
    }

    private var currentMutationContext: ProfileMutationContext {
        ProfileMutationContext(generation: profileManager.editGeneration,
                               profileID: profileManager.activeProfile.id,
                               userID: SupabaseService.shared.currentUser?.id)
    }

    private func parseRawText() {
        let textToParse = profileManager.activeProfile.resumeText
        guard !textToParse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        parseTask?.cancel()
        let context = currentMutationContext
        let operationID = UUID()
        parseOperationID = operationID
        isParsing = true
        parseError = nil
        parseConfirmation = nil

        parseTask = Task {
            defer {
                if parseOperationID == operationID {
                    isParsing = false
                    parseTask = nil
                }
            }
            do {
                let parsedData = try await ResumeParsingService.shared.parseText(textToParse)

                await MainActor.run {
                    guard !Task.isCancelled,
                          parseOperationID == operationID,
                          currentMutationContext == context,
                          profileManager.activeProfile.resumeText == textToParse else { return }
                    var updatedProfile = profileManager.activeProfile

                    if let industry = parsedData.industry, !industry.isEmpty {
                        updatedProfile.industry = industry
                    }
                    // `companyName` is the *target* company ("You're speaking with
                    // someone at …"). A CV's company is the user's own employer, so
                    // it must not overwrite the target (Windows already skips it).
                    if let role = parsedData.role, !role.isEmpty {
                        updatedProfile.role = role
                    }
                    if let experienceLevel = parsedData.experienceLevel, !experienceLevel.isEmpty {
                        updatedProfile.experienceLevel = experienceLevel
                    }
                    // `resumeText` stays the full text the user supplied. The
                    // parser's `extraContext` is a 2-3 sentence summary; writing it
                    // over the CV left the answer model without the employers,
                    // metrics, degree and certifications it is told to answer from.

                    let changed = [
                        updatedProfile.role != profileManager.activeProfile.role ? "role" : nil,
                        updatedProfile.experienceLevel != profileManager.activeProfile.experienceLevel ? "level" : nil,
                        updatedProfile.industry != profileManager.activeProfile.industry ? "industry" : nil
                    ].compactMap { $0 }
                    profileManager.saveProfile(updatedProfile)
                    isParsing = false
                    withAnimation(.easeOut(duration: 0.2)) {
                        parseConfirmation = changed.isEmpty
                            ? "Résumé read. Nothing new to fill in."
                            : "Updated your " + ListFormatter.localizedString(byJoining: changed) + " below."
                    }
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled, parseOperationID == operationID,
                          currentMutationContext == context else { return }
                    self.parseError = ErrorPresentation.message(for: error, fallback: "Couldn't read that résumé. Try a different file.")
                    self.isParsing = false
                }
            }
        }
    }

    private func handleFileImport(result: Result<[URL], Error>) {
        guard let context = importContext, currentMutationContext == context else { return }
        importContext = nil
        do {
            guard let selectedFile = try result.get().first else { return }

            if selectedFile.startAccessingSecurityScopedResource() {
                defer { selectedFile.stopAccessingSecurityScopedResource() }

                var extractedText = ""

                if selectedFile.pathExtension.lowercased() == "pdf" {
                    if let pdfDocument = PDFDocument(url: selectedFile) {
                        for i in 0..<pdfDocument.pageCount {
                            if let page = pdfDocument.page(at: i), let text = page.string {
                                extractedText += text + "\n"
                            }
                        }
                    } else {
                        self.parseError = "Could not read PDF content."
                        return
                    }
                } else {
                    extractedText = try String(contentsOf: selectedFile)
                }

                if !extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    var updatedProfile = profileManager.activeProfile
                    updatedProfile.resumeText = extractedText
                    profileManager.saveProfile(updatedProfile)

                    parseRawText()
                } else {
                    self.parseError = "The selected file appears to be empty or unreadable."
                }
            } else {
                self.parseError = "Permission denied to access the file."
            }
        } catch {
            self.parseError = ErrorPresentation.message(for: error, fallback: "Couldn't read that file. Check it isn't open elsewhere and try again.")
        }
    }
}


// MARK: - LanguageSupportNote

/// One line under a language picker saying which model handles the choice and
/// whether it is supported, so an unsupported pairing is visible before a
/// meeting starts and not discovered as missing captions during one.
private struct LanguageSupportNote: View {
    let level: TranscriptionLanguageSupport.Level
    let text: String

    private var icon: String {
        switch level {
        case .supported: return "checkmark.circle.fill"
        case .supportedWithNote: return "info.circle.fill"
        case .unsupported: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch level {
        case .supported: return .statusSuccess
        case .supportedWithNote: return .secondary
        case .unsupported: return .statusWarning
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Color.settingsSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
