import SwiftUI
import UniformTypeIdentifiers
import PDFKit

public struct InterviewSetupView: View {
    @ObservedObject private var profileManager = ProfileManager.shared
    
    @State private var isParsing = false
    @State private var parseError: String? = nil
    @State private var isFileImporterPresented = false
    
    // Language Settings (from AppStorage)
    @AppStorage("onboardingMeetingAudioLanguage") private var meetingAudioLanguage: String = "English"

    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProfileHeaderView()
            
            VStack(alignment: .leading, spacing: 18) {
                
                // --- SECTION 1: YOUR PROFILE ---
                ModernSettingsSection("Smart Profile Fill", icon: "wand.and.stars") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Paste your Resume or LinkedIn profile here. AI will extract your details automatically.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            
                        fieldEditor(
                            text: profileBinding(\.resumeText),
                            // Short on purpose: the line above this section
                            // already explains what to paste and why.
                            placeholder: "Paste text here…",
                            height: 72
                        )
                            
                        if let error = parseError {
                            Text(error)
                                .font(.system(size: 11))
                                .foregroundStyle(.statusDanger)
                        }
                            
                        HStack {
                            Spacer()
                            
                            Button(action: {
                                isFileImporterPresented = true
                            }) {
                                HStack(spacing: 8) {
                                    Image(systemName: "doc.badge.plus")
                                    Text("Upload Resume")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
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
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(
                                Color.brandOrange.opacity(canParseResume ? 1 : 0.45),
                                in: Capsule()
                            )
                            .buttonStyle(.plain)
                            .accessibilityLabel("Parse and autofill profile")
                            .disabled(isParsing || profileManager.activeProfile.resumeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                
                // --- SECTION 2: TARGET JOB ---
                ModernSettingsSection("Target Job Details", icon: "briefcase.fill") {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            label("Company Name")
                            TextField("e.g. Google, Apple...", text: profileBinding(\.companyName))
                                .textFieldStyle(.roundedBorder)
                        }
                        
                        VStack(alignment: .leading, spacing: 6) {
                            label("Job Description")
                            fieldEditor(
                                text: profileBinding(\.jobDescription),
                                placeholder: "Paste the job post, or a few lines about the role…",
                                height: 60
                            )
                        }
                        
                        HStack {
                            label("Meeting Type")
                            Spacer()
                            Picker("", selection: profileBinding(\.meetingType)) {
                                ForEach(MeetingType.allCases, id: \.self) { type in
                                    Text(type.displayName).tag(type)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.regular)
                            .frame(width: 200)
                        }
                    }
                }
                
                // --- SECTION 3: AI BEHAVIOR ---
                ModernSettingsSection("AI Response Persona", icon: "sparkles") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            label("Response Tone")
                            Spacer()
                            Picker("", selection: profileBinding(\.tone)) {
                                ForEach(ResponseTone.allCases, id: \.self) { tone in
                                    Text(tone.displayName).tag(tone)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.regular)
                            .frame(width: 200)
                        }
                        
                        HStack {
                            label("Response Length")
                            Spacer()
                            Picker("", selection: profileBinding(\.length)) {
                                ForEach(ResponseLength.allCases, id: \.self) { length in
                                    Text(length.displayName).tag(length)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.regular)
                            .frame(width: 200)
                        }

                        Text("Adaptive: short prompts stay short, while deeper questions can expand up to your selected level.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        
                        if profileManager.activeProfile.meetingType == .clientCall {
                            Text("Client calls always use clear, plain prose so answers sound natural when spoken. Bullet and language styling are applied automatically.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    label("Use Bullet Points")
                                    Spacer()
                                    Toggle("", isOn: profileBinding(\.useBulletPoints))
                                        .toggleStyle(.switch)
                                        .labelsHidden()
                                        .controlSize(.small)
                                        .accessibilityLabel("Use Bullet Points")
                                }

                                HStack {
                                    label("Simple Language")
                                    Spacer()
                                    Toggle("", isOn: profileBinding(\.simpleLanguage))
                                        .toggleStyle(.switch)
                                        .labelsHidden()
                                        .controlSize(.small)
                                        .accessibilityLabel("Simple Language")
                                }
                            }
                        }
                        
                        VStack(alignment: .leading, spacing: 6) {
                            label("Extra Context / Instructions")
                            fieldEditor(
                                text: profileBinding(\.extraContext),
                                placeholder: "Anything else the assistant should know…",
                                height: 60
                            )
                        }
                    }
                }
                
                // --- SECTION 4: LANGUAGE ---
                ModernSettingsSection("Language", icon: "globe") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                label("Output Language")
                                Text("Language the AI uses to respond")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: profileBinding(\.interviewLanguage)) {
                                ForEach(SupportedLanguage.all) { lang in
                                    Text(lang.displayName).tag(lang.code)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.regular)
                            .frame(width: 200)
                        }
                        
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                label("Meeting Audio Language")
                                Text("Choose Auto-detect when speakers may change languages")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: meetingAudioLanguageBinding) {
                                Text(WhisperModelResolver.automaticLanguageDisplayName)
                                    .tag(WhisperModelResolver.automaticLanguageDisplayName)
                                ForEach(SupportedLanguage.all) { lang in
                                    Text(lang.displayName).tag(lang.displayName)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.regular)
                            .frame(width: 200)
                        }
                    }
                }
            }
        }
        .onDisappear {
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

    private var canParseResume: Bool {
        !isParsing && !profileManager.activeProfile.resumeText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    /// A `TextEditor` styled to read as a field.
    ///
    /// A bare `TextEditor` draws no border and no placeholder, so on this dark
    /// card the Job Description, Extra Context and resume boxes were invisible:
    /// a bare label with empty space under it, sitting directly below a Company
    /// Name field that *is* bordered (`.roundedBorder`). Nothing told the user
    /// those areas could be typed into. This gives them the same edge and the
    /// same prompt text a `TextField` gets.
    private func fieldEditor(
        text: Binding<String>,
        placeholder: String,
        height: CGFloat
    ) -> some View {
        TextEditor(text: text)
            .font(.system(size: 13))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                // `TextEditor` has no prompt of its own. Hit-testing is disabled
                // so the placeholder never swallows the click that focuses the
                // editor underneath it.
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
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
    
    private func parseRawText() {
        let textToParse = profileManager.activeProfile.resumeText
        guard !textToParse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        isParsing = true
        parseError = nil
        
        Task {
            do {
                let parsedData = try await ResumeParsingService.shared.parseText(textToParse)
                
                await MainActor.run {
                    var updatedProfile = profileManager.activeProfile
                    
                    if let industry = parsedData.industry, !industry.isEmpty {
                        updatedProfile.industry = industry
                    }
                    if let companyName = parsedData.companyName, !companyName.isEmpty {
                        updatedProfile.companyName = companyName
                    }
                    if let role = parsedData.role, !role.isEmpty {
                        updatedProfile.role = role
                    }
                    if let experienceLevel = parsedData.experienceLevel, !experienceLevel.isEmpty {
                        updatedProfile.experienceLevel = experienceLevel
                    }
                    if let extraContext = parsedData.extraContext, !extraContext.isEmpty {
                        updatedProfile.resumeText = extraContext
                    }
                    
                    profileManager.saveProfile(updatedProfile)
                    isParsing = false
                }
            } catch {
                await MainActor.run {
                    self.parseError = ErrorPresentation.message(for: error, fallback: "Couldn't read that résumé. Try a different file.")
                    self.isParsing = false
                }
            }
        }
    }
    
    private func handleFileImport(result: Result<[URL], Error>) {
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
                    
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.parseRawText()
                    }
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
