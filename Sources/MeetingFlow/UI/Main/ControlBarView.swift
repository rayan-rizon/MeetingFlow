import SwiftUI
import AppKit

// MARK: - ControlBarView

@MainActor
struct ControlBarView: View {
    @ObservedObject private var sttService = STTService.shared
    @ObservedObject private var authService = SupabaseService.shared
    @ObservedObject private var profileManager = ProfileManager.shared
    @Environment(\.colorScheme) var colorScheme
    @State private var hoveringShowHide = false
    @State private var showProfilePopover = false
    @State private var showSettingsPopover = false
    @State private var isHoveringProfile = false
    @State private var isHoveringSettings = false
    @State private var isHoveringStart = false
    @State private var isHoveringSignIn = false
    @State private var isHoveringMinimize = false
    @AppStorage("isControlBarMinimized") private var isMinimized: Bool = false

    var body: some View {
        Group {
            if isMinimized {
                minimizedBar
            } else {
                expandedBar
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: isMinimized)
    }

    // MARK: - Minimized Pill

    /// Ultra-compact pill: waveform icon + optional live dot + expand chevron
    private var minimizedBar: some View {
        HStack(spacing: 8) {
            // App logo
            AppLogoMarkView(size: 16)

            // Live recording indicator (only visible during active meeting)
            if sttService.isListening {
                Circle()
                    .fill(Color.red)
                    .frame(width: 6, height: 6)
                    .shadow(color: .red.opacity(0.8), radius: 3)
                    .symbolEffect(.pulse, isActive: true)
                    .transition(.scale.combined(with: .opacity))
            }

            // Expand button
            Button(action: toggleMinimize) {
                Image(systemName: isHoveringMinimize ? "chevron.left" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.primary.opacity(isHoveringMinimize ? 1.0 : 0.6))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringMinimize = $0 }
            .help("Expand control bar")
            .accessibilityLabel("Expand control bar")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    // MARK: - Expanded Bar

    private var expandedBar: some View {
        HStack(spacing: 10) {
            
            // App logo
            AppLogoMarkView(size: 24)
                .padding(.leading, 8)
            
            ZStack {
                if authService.isLoading {
                    // Loading State
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                        Text("Connecting...")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.gray.opacity(0.15))
                    )
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else if !authService.isAuthenticated {
                    // Sign In Button
                    Button(action: {
                        if let appDelegate = NSApp.delegate as? AppDelegate {
                            appDelegate.showAuthGate()
                        }
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 14, weight: .bold))
                                .symbolEffect(.bounce, value: isHoveringSignIn)
                            Text("Sign In")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(Color.brandOrange)
                        )
                        .foregroundColor(.white)
                        .shadow(color: Color.brandOrange.opacity(0.3), radius: isHoveringSignIn ? 8 : 4, y: isHoveringSignIn ? 4 : 2)
                        .scaleEffect(isHoveringSignIn ? 1.03 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .onHover { h in isHoveringSignIn = h }
                    .fixedSize(horizontal: true, vertical: false)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else {
                    // Start/Stop Meeting Button
                    Button(action: toggleMeeting) {
                        HStack(spacing: 8) {
                            Image(systemName: sttService.isListening ? "stop.circle.fill" : "play.circle.fill")
                                .font(.system(size: 15, weight: .bold))
                                .symbolEffect(.pulse, isActive: sttService.isListening)
                            Text(sttService.isListening ? "Stop Meeting" : "Start Meeting")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(
                            ZStack {
                                Capsule().fill(sttService.isListening ? Color.red : Color.brandOrange)
                                Capsule()
                                    .stroke(Color.white.opacity(0.15), lineWidth: 0.5)
                            }
                        )
                        .foregroundColor(.white)
                        .shadow(color: (sttService.isListening ? Color.red : Color.brandOrange).opacity(0.35), 
                                radius: isHoveringStart ? 10 : 5, 
                                y: isHoveringStart ? 5 : 2)
                        .scaleEffect(isHoveringStart ? 1.04 : 1.0)
                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHoveringStart)
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .onHover { h in
                        isHoveringStart = h
                    }
                    .accessibilityLabel(sttService.isListening ? "Stop Meeting" : "Start Meeting")
                    .accessibilityHint(sttService.isListening ? "Stops the current meeting session" : "Starts a new meeting session")
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: authService.isLoading)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: authService.isAuthenticated)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: sttService.isListening)

            Divider()
                .frame(height: 20)
                .opacity(0.2)
            
            // Clear Transcript
            controlButton(title: "New Session", icon: "plus.circle.fill") {
                // Show the overlay first so OverlayView is mounted, then request the
                // clear on the next runloop — its .newSessionRequested listener only
                // exists while the overlay is visible (this also shows the undo toast).
                NotificationCenter.default.post(name: .showTranscript, object: nil)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .newSessionRequested, object: nil)
                }
            }
            
            // Show/Hide
            controlButton(title: "Show/Hide", icon: "macwindow.badge.plus", hint1: "⌥", hint2: "Space") {
                NotificationCenter.default.post(name: .toggleTranscript, object: nil)
            }
            
            HStack(spacing: 8) {
                profileChipButton
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringProfile = hovering
                    }
                    .popover(isPresented: $showProfilePopover, arrowEdge: .bottom) {
                        ControlBarProfilePopover(isPresented: $showProfilePopover)
                    }

                settingsGearButton
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringSettings = hovering
                    }
                    .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                        ControlBarSettingsPopover(isPresented: $showSettingsPopover)
                    }

                // Minimize / collapse button
                minimizeButton
            }
            .padding(.trailing, 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        // Background and border moved to UnifiedView
    }

    // MARK: - Minimize Button

    private var minimizeButton: some View {
        Button(action: toggleMinimize) {
            Image(systemName: isHoveringMinimize ? "chevron.left" : "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isHoveringMinimize ? .primary : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(isHoveringMinimize ? 0.08 : 0.0))
                )
                .contentShape(Rectangle())
                .animation(.spring(response: 0.3, dampingFraction: 0.65), value: isHoveringMinimize)
        }
        .buttonStyle(.plain)
        .onHover { isHoveringMinimize = $0 }
        .help("Minimize control bar")
        .accessibilityLabel("Minimize control bar")
        .accessibilityHint("Collapses the bar to a compact icon")
    }

    // MARK: - Minimize Toggle

    private func toggleMinimize() {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            isMinimized.toggle()
        }
        NotificationCenter.default.post(
            name: .controlBarMinimized,
            object: isMinimized
        )
    }
    
    private func toggleMeeting() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }

        // Auth check — if not signed in, show the auth gate
        guard SupabaseService.shared.isAuthenticated else {
            appDelegate.showAuthGate()
            return
        }
        
        if sttService.isListening {
            // Snapshot session data BEFORE stopping (data is still in memory)
            let turns = ConversationContextManager.shared.history
            let responses = ResponseManager.shared.responseHistory
            let profileName = ProfileManager.shared.activeProfile.profileName
            let cost = ResponseManager.shared.sessionCost
            let inputTokens = ResponseManager.shared.inputTokensThisSession
            let outputTokens = ResponseManager.shared.outputTokensThisSession

            // Generate the post-meeting report
            if !turns.isEmpty {
                MeetingReportService.shared.generateReport(
                    turns: turns,
                    responses: responses,
                    profileName: profileName,
                    sessionCost: cost,
                    inputTokens: inputTokens,
                    outputTokens: outputTokens
                )
            }

            // Save session immediately while currentReport is still set.
            // If deferred to startNewSession(), dismissReport() may clear the report first.
            ResponseManager.shared.saveCurrentSession()

            appDelegate.stopAudioPipeline()
        } else {
            appDelegate.startAudioPipeline()
            // Dismiss any lingering report when starting a new meeting
            MeetingReportService.shared.dismissReport()
            // Automatically show transcript in unified window
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        }
    }
    
    private func controlButton(title: String, icon: String, hint1: String = "", hint2: String = "", action: @escaping () -> Void) -> some View {
        ControlActionButton(title: title, icon: icon, hint1: hint1, hint2: hint2, action: action)
    }

    private var profileChipButton: some View {
        Button(action: {
            showSettingsPopover = false
            showProfilePopover.toggle()
        }) {
            HStack(spacing: 7) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(isHoveringProfile ? 1.0 : 0.85))

                Text(profileManager.activeProfile.profileName)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(isHoveringProfile ? 1.0 : 0.95))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.primary.opacity(isHoveringProfile ? 1.0 : 0.7))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                ZStack {
                    // 1. Lightweight liquid foundation
                    Capsule()
                        .fill(colorScheme == .dark ? Color.black.opacity(0.34) : Color.white.opacity(0.42))
                    
                    // 2. Reflective layer
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .light ? 0.36 : 0.08),
                                    Color.primary.opacity(isHoveringProfile ? 0.06 : 0.025)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    
                    // 3. Glass material
                    Capsule()
                        .fill(.ultraThinMaterial)
                }
            )
            .overlay(
                ZStack {
                    // Crisp Specular Edge
                    Capsule()
                        .stroke(Color.white.opacity(colorScheme == .light ? 0.35 : 0.10), lineWidth: 0.5)
                    
                    // Glass border
                    Capsule()
                        .strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? (isHoveringProfile ? 0.10 : 0.05) : (isHoveringProfile ? 0.25 : 0.15)),
                            lineWidth: isHoveringProfile ? 0.8 : 0.4
                        )
                }
            )
            .scaleEffect(isHoveringProfile ? 1.02 : 1.0)
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var settingsGearButton: some View {
        Button(action: {
            showProfilePopover = false
            showSettingsPopover.toggle()
        }) {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 15))
                .foregroundStyle(isHoveringSettings ? .primary : .secondary)
                .rotationEffect(.degrees(isHoveringSettings ? 45 : 0))
                .scaleEffect(isHoveringSettings ? 1.15 : 1.0)
                .animation(.spring(response: 0.35, dampingFraction: 0.6), value: isHoveringSettings)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .accessibilityHint("Opens settings menu")
    }
}

// MARK: - Specialized Buttons

struct ControlActionButton: View {
    @Environment(\.colorScheme) var colorScheme
    let title: String
    let icon: String
    let hint1: String
    let hint2: String
    let action: () -> Void
    
    @State private var isHovered = false
    @State private var isAnimatingClick = false
    
    var body: some View {
        Button(action: {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) {
                isAnimatingClick = true
            }
            action()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                withAnimation { isAnimatingClick = false }
            }
        }) {
            HStack(spacing: 12) {
                // Icon + Text
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary.opacity(isHovered ? 1.0 : 0.8))
                        .symbolEffect(.bounce, value: isHovered || isAnimatingClick)
                    
                    Text(title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary.opacity(isHovered ? 1.0 : 0.9))
                }
                
                // Keyboard Hints (only shown for buttons with a real shortcut)
                if !hint1.isEmpty || !hint2.isEmpty {
                    HStack(spacing: 3) {
                        if !hint1.isEmpty { keyboardHint(title: hint1) }
                        if !hint2.isEmpty { keyboardHint(title: hint2) }
                    }
                    .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                ZStack {
                    // 1. Lightweight liquid foundation
                    Capsule()
                        .fill(colorScheme == .dark ? Color.black.opacity(0.34) : Color.white.opacity(0.42))
                    
                    // 2. Reflective layer
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .light ? 0.36 : 0.08),
                                    Color.primary.opacity(isHovered ? 0.06 : 0.025)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    
                    // 3. Glass material
                    Capsule()
                        .fill(.ultraThinMaterial)
                }
            )
            .overlay(
                ZStack {
                    // Crisp Specular Edge
                    Capsule()
                        .stroke(Color.white.opacity(colorScheme == .light ? 0.35 : 0.10), lineWidth: 0.5)
                    
                    // Glass border
                    Capsule()
                        .strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? (isHovered ? 0.10 : 0.05) : (isHovered ? 0.25 : 0.15)),
                            lineWidth: isHovered ? 0.8 : 0.4
                        )
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .scaleEffect(isAnimatingClick ? 0.95 : (isHovered ? 1.02 : 1.0))
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovered)
        .onHover { h in
            isHovered = h
        }
    }
    
    private func keyboardHint(title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isHovered ? Color.primary.opacity(0.1) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isHovered ? Color.primary.opacity(0.3) : Color.secondary.opacity(0.2), lineWidth: 0.5)
            )
    }
}

// MARK: - Settings Popover

@MainActor
struct ControlBarProfilePopover: View {
    @Binding var isPresented: Bool
    @Environment(\.colorScheme) var colorScheme
    @ObservedObject private var profileManager = ProfileManager.shared
    @AppStorage("isStealthMode") private var isStealthMode: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Active Profile")
                .font(.system(size: 14, weight: .bold))

            Text("Choose the profile used for live coaching")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Divider().opacity(0.12)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(profileManager.profiles) { profile in
                    profileSwitchRow(profile: profile)
                }
            }

            if profileManager.profiles.count > 1 {
                Divider().opacity(0.12)
                Button(action: {
                    guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
                    appDelegate.showSettings()
                    isPresented = false
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12))
                            .frame(width: 16, alignment: .center)
                        Text("Manage Profiles in Settings")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundColor(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(width: 260)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(colorScheme == .light ? Color.white.opacity(0.4) : Color.black.opacity(0.3))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    LinearGradient(colors: [Color.primary.opacity(0.15), Color.primary.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.75
                )
        )
        .stealthModeWindow(isStealthMode: isStealthMode)
    }

    private func profileSwitchRow(profile: UserProfile) -> some View {
        Button(action: {
            profileManager.setActiveProfile(id: profile.id)
            isPresented = false
        }) {
            HStack(spacing: 8) {
                Image(systemName: profile.id == profileManager.activeProfile.id ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(profile.id == profileManager.activeProfile.id ? .blue : .secondary)
                    .frame(width: 16, alignment: .center)
                Text(profile.profileName)
                    .font(.system(size: 13, weight: profile.id == profileManager.activeProfile.id ? .semibold : .medium))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundColor(profile.id == profileManager.activeProfile.id ? .primary : .secondary)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(profile.id == profileManager.activeProfile.id ? Color.blue.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
struct ControlBarSettingsPopover: View {
    @Environment(\.colorScheme) var colorScheme
    @Binding var isPresented: Bool
    @AppStorage("enableSystemAudio") private var enableSystemAudio: Bool = true
    @AppStorage("isStealthMode") private var isStealthMode: Bool = true
    @ObservedObject private var auth = SupabaseService.shared
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings")
                .font(.system(size: 14, weight: .bold))
                .padding(.bottom, 0)
            
            Divider().opacity(colorScheme == .light ? 0.3 : 0.1)
                .padding(.vertical, 0)
            
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Capture System Audio", isOn: $enableSystemAudio)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: enableSystemAudio) { _, newValue in
                        Task { @MainActor in
                            guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
                            if STTService.shared.isListening {
                                if newValue {
                                    await appDelegate.startSystemAudioCapture()
                                } else {
                                    appDelegate.stopSystemAudioCapture()
                                }
                            }
                        }
                    }
                    
                Toggle("Stealth Mode", isOn: $isStealthMode)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            
            Divider().opacity(colorScheme == .light ? 0.3 : 0.1)
                .padding(.vertical, 0)
            
            // Actions
            VStack(alignment: .leading, spacing: 4) {
                actionRow(title: "Full Settings", icon: "slider.horizontal.3", color: .primary) {
                    guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
                    appDelegate.showSettings()
                }
                
                actionRow(title: "Quit Meeting Flow", icon: "power", color: .secondary) {
                    NSApplication.shared.terminate(nil)
                }
            }

            Divider().opacity(colorScheme == .light ? 0.3 : 0.1)
                .padding(.vertical, 0)

            // Auth-aware sign-in / sign-out
            if auth.isAuthenticated {
                VStack(alignment: .leading, spacing: 4) {
                    if let email = auth.currentUser?.email {
                        Text(email)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 10)
                    }
                    actionRow(title: "Sign Out", icon: "rectangle.portrait.and.arrow.right", color: .red) {
                        Task { await SupabaseService.shared.signOut() }
                    }
                }
            } else {
                actionRow(title: "Sign In", icon: "person.crop.circle.badge.plus", color: .brandOrange) {
                    if let appDelegate = NSApp.delegate as? AppDelegate {
                        appDelegate.showAuthGate()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 250)
        .background(
            ZStack {
                // Background base layer for whiteness/vibrancy with liquid glass feel
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(colorScheme == .light ? Color.white.opacity(0.4) : Color.black.opacity(0.3))
                
                // System material for the glass effect
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    LinearGradient(colors: [Color.primary.opacity(0.15), Color.primary.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.75
                )
        )
        .stealthModeWindow(isStealthMode: isStealthMode)
    }
    
    private func actionRow(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        SettingsActionRow(title: title, icon: icon, color: color, action: action)
    }
}

struct SettingsActionRow: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .frame(width: 16, alignment: .center)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundColor(isHovered ? .white : (color == .primary ? .primary : color))
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Color.blue.opacity(0.9) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in
            isHovered = h
        }
    }
}

// MARK: - Native Cursor Tracking - Moved to View+Cursor.swift


#Preview {
    ControlBarView()
        .padding()
}
