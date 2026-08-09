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
        VStack(alignment: .leading, spacing: 32) {
            ProfileHeaderView()
            
            VStack(alignment: .leading, spacing: 28) {
                
                // --- SECTION 1: YOUR PROFILE ---
                ModernSettingsSection("Smart Profile Fill", icon: "wand.and.stars") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Paste your Resume or LinkedIn profile here. AI will extract your details automatically.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            
                        TextEditor(text: profileBinding(\.resumeText))
                            .scrollContentBackground(.hidden)
                            .frame(height: 90)
                            .padding(8)
                            .background(Color.primary.opacity(0.04))
                            .background(.ultraThinMaterial)
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                            )
                            .font(.system(size: 13))
                            
                        if let error = parseError {
                            Text(error)
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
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
                            .controlSize(.large)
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
                            .buttonStyle(.borderedProminent)
                            .tint(.purple)
                            .controlSize(.large)
                            .disabled(isParsing || profileManager.activeProfile.resumeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                
                // --- SECTION 2: TARGET JOB ---
                ModernSettingsSection("Target Job Details", icon: "briefcase.fill") {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            label("Job Post URL (Optional)")
                            TextField("Paste URL here...", text: profileBinding(\.jobPostURL))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                        }
                        
                        VStack(alignment: .leading, spacing: 8) {
                            label("Company Name")
                            TextField("e.g. Google, Apple...", text: profileBinding(\.companyName))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                        }
                        
                        VStack(alignment: .leading, spacing: 8) {
                            label("Job Description")
                            TextEditor(text: profileBinding(\.jobDescription))
                                .scrollContentBackground(.hidden)
                                .frame(height: 80)
                                .padding(8)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                                .font(.system(size: 13))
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
                            .controlSize(.large)
                            .frame(width: 220)
                        }
                    }
                }
                
                // --- SECTION 3: AI BEHAVIOR ---
                ModernSettingsSection("AI Response Persona", icon: "sparkles") {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            label("Response Tone")
                            Spacer()
                            Picker("", selection: profileBinding(\.tone)) {
                                ForEach(ResponseTone.allCases, id: \.self) { tone in
                                    Text(tone.displayName).tag(tone)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .frame(width: 220)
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
                            .controlSize(.large)
                            .frame(width: 220)
                        }

                        Text("Adaptive: short prompts stay short, while deeper questions can expand up to your selected level.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                label("Use Bullet Points")
                                Spacer()
                                Toggle("", isOn: profileBinding(\.useBulletPoints))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .controlSize(.small)
                            }
                            
                            HStack {
                                label("Simple Language")
                                Spacer()
                                Toggle("", isOn: profileBinding(\.simpleLanguage))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .controlSize(.small)
                            }
                        }
                        
                        VStack(alignment: .leading, spacing: 8) {
                            label("Extra Context / Instructions")
                            TextEditor(text: profileBinding(\.extraContext))
                                .scrollContentBackground(.hidden)
                                .frame(height: 80)
                                .padding(8)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                                .font(.system(size: 13))
                        }
                    }
                }
                
                // --- SECTION 4: LANGUAGE ---
                ModernSettingsSection("Language", icon: "globe") {
                    VStack(alignment: .leading, spacing: 20) {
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
                            .controlSize(.large)
                            .frame(width: 220)
                        }
                        
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                label("Meeting Audio Language")
                                Text("Primary language spoken in the meeting")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: meetingAudioLanguageBinding) {
                                ForEach(SupportedLanguage.all) { lang in
                                    Text(lang.displayName).tag(lang.displayName)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .frame(width: 220)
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

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.secondary)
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
                    self.parseError = error.localizedDescription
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
            self.parseError = "Error reading file: \(error.localizedDescription)"
        }
    }
}
