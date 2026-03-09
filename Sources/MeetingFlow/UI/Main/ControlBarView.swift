import SwiftUI
import AppKit

// MARK: - ControlBarView

@MainActor
struct ControlBarView: View {
    @ObservedObject private var sttService = STTService.shared
    @ObservedObject private var authService = SupabaseService.shared
    @Environment(\.colorScheme) var colorScheme
    @State private var hoveringShowHide = false
    @State private var showSettingsPopover = false
    @State private var isHoveringSettings = false
    @State private var isHoveringStart = false
    @State private var isHoveringSignIn = false

    
    var body: some View {
        HStack(spacing: 16) {
            
            // App Icon
            Image(systemName: "waveform.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .symbolRenderingMode(.palette)
                .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.6) : Color.white, LinearGradient(colors: [.yellow, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))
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
                    .padding(.vertical, 8)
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
                            Text("Sign In")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(Color(red: 1.0, green: 0.62, blue: 0.04)) // Premium Vibrant Orange
                        )
                        .foregroundColor(.white)
                        .shadow(color: Color.orange.opacity(0.15), radius: 6, y: 3)
                    }
                    .buttonStyle(.plain)
                    .onHover { h in isHoveringSignIn = h }
                    .fixedSize(horizontal: true, vertical: false)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else {
                    // Start/Stop Interview Button
                    Button(action: toggleInterview) {
                        HStack(spacing: 8) {
                            Image(systemName: sttService.isListening ? "waveform" : "mic.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text(sttService.isListening ? "Stop Interview" : "Start Interview")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(sttService.isListening 
                                    ? LinearGradient(colors: [Color.red, Color.red.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                                    : LinearGradient(colors: [Color.orange, Color(hue: 0.1, saturation: 0.9, brightness: 0.9)], startPoint: .top, endPoint: .bottom))
                        )
                        .foregroundColor(.white)
                        .shadow(color: (sttService.isListening ? Color.red : Color.orange).opacity(0.15), radius: 6, y: 3)
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .onHover { h in 
                        isHoveringStart = h
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: authService.isLoading)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: authService.isAuthenticated)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: sttService.isListening)
            
            Divider()
                .frame(height: 20)
                .opacity(0.2)
            
            // Clear Transcript
            controlButton(title: "New Session", icon: "plus.circle.fill", hint1: "⌘", hint2: "N") {
                ResponseManager.shared.startNewSession()
            }
            
            // Show/Hide
            controlButton(title: "Show/Hide", icon: "macwindow.badge.plus", hint1: "⌥", hint2: "Space") {
                NotificationCenter.default.post(name: .toggleTranscript, object: nil)
            }
            
            // Settings
            Button(action: { showSettingsPopover.toggle() }) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(isHoveringSettings ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
            .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                ControlBarSettingsPopover()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        // Background and border moved to UnifiedView
    }
    
    private func toggleInterview() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }

        // Auth check — if not signed in, show the auth gate
        guard SupabaseService.shared.isAuthenticated else {
            appDelegate.showAuthGate()
            return
        }
        
        if sttService.isListening {
            appDelegate.stopAudioPipeline()
        } else {
            appDelegate.startAudioPipeline()
            // Automatically show transcript in unified window
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        }
    }
    
    private func controlButton(title: String, icon: String, hint1: String, hint2: String, action: @escaping () -> Void) -> some View {
        ControlActionButton(title: title, icon: icon, hint1: hint1, hint2: hint2, action: action)
    }
}

// MARK: - Specialized Buttons

struct ControlActionButton: View {
    let title: String
    let icon: String
    let hint1: String
    let hint2: String
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                // Icon + Text
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(isHovered ? Color.primary : Color.primary.opacity(0.8))
                    
                    Text(title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(isHovered ? Color.primary : Color.primary.opacity(0.9))
                }
                
                // Keyboard Hints
                HStack(spacing: 3) {
                    Text(hint1)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).stroke(isHovered ? Color.primary.opacity(0.4) : Color.secondary.opacity(0.4)))
                    Text(hint2)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).stroke(isHovered ? Color.primary.opacity(0.4) : Color.secondary.opacity(0.4)))
                }
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .onHover { h in
            isHovered = h
        }
    }
}

// MARK: - Settings Popover

@MainActor
struct ControlBarSettingsPopover: View {
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("enableSystemAudio") private var enableSystemAudio: Bool = false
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
                actionRow(title: "Sign In", icon: "person.crop.circle.badge.plus", color: .orange) {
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
                // Background base layer for whiteness/vibrancy
                RoundedRectangle(cornerRadius: 16)
                    .fill(colorScheme == .light 
                        ? Color.white.opacity(0.85) 
                        : Color.black.opacity(0.4))
                
                // System material for the glass effect
                RoundedRectangle(cornerRadius: 16)
                    .fill(.ultraThinMaterial)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(colorScheme == .light ? 0.15 : 0.2), lineWidth: 0.5)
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
