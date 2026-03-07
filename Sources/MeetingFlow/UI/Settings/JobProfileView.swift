import SwiftUI
import UniformTypeIdentifiers
import PDFKit

public struct JobProfileView: View {
    @ObservedObject private var profileManager = ProfileManager.shared
    
    @State private var isParsing = false
    @State private var parseError: String? = nil
    @State private var isFileImporterPresented = false
    
    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            ProfileHeaderView()
            
            VStack(alignment: .leading, spacing: 28) {
                ModernSettingsSection("Smart Profile Fill", icon: "wand.and.stars") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Paste your Resume or LinkedIn profile here. AI will extract your details automatically.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            
                        TextEditor(text: profileBinding(\.resumeText))
                            .scrollContentBackground(.hidden) // Remove default white background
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
                    }
                }
                
                ModernSettingsSection("Professional Context", icon: "person.text.rectangle.fill") {
                    VStack(alignment: .leading, spacing: 18) {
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
                        

                        
                        HStack {
                            label("Industry")
                            Spacer()
                            TextField("e.g. Technology", text: profileBinding(\.industry))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                                .frame(width: 220)
                        }
                        
                        HStack {
                            label("Role")
                            Spacer()
                            TextField("e.g. Software Engineer", text: profileBinding(\.role))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                                .frame(width: 220)
                        }
                        
                        HStack {
                            label("Experience Level")
                            Spacer()
                            TextField("e.g. Senior", text: profileBinding(\.experienceLevel))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(0.04))
                                .background(.ultraThinMaterial)
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                                .frame(width: 220)
                        }
                    }
                }
            }
        }
        .onDisappear {
            // Flush any pending debounced save when leaving the view
            profileManager.flushPendingSave()
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.pdf, .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result: result)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.secondary)
    }
    
    /// Creates a binding that uses debounced saving for text fields to prevent UI freezes.
    /// The debounce ensures saves only happen 400ms after the user stops typing.
    private func profileBinding<T>(_ keyPath: WritableKeyPath<UserProfile, T>) -> Binding<T> {
        Binding(
            get: { profileManager.activeProfile[keyPath: keyPath] },
            set: { newValue in
                var updatedProfile = profileManager.activeProfile
                updatedProfile[keyPath: keyPath] = newValue
                // Use debounced save to prevent excessive @Published updates during typing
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
                        // Populate with the extracted professional summary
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
                    
                    // Trigger parse after a slight delay so UI can update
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
