import AppKit
import SwiftUI

// MARK: - Shared text

private struct OBTitle: ViewModifier {
    var size: CGFloat
    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: .semibold))
            // Large type wants tighter tracking: letters read too far apart as they grow.
            .tracking(-size * 0.026)
            .foregroundStyle(OB.fg)
            .lineSpacing(-2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    fileprivate func obTitle(_ size: CGFloat = 31) -> some View { modifier(OBTitle(size: size)) }
}

private struct OBSubtitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(OB.muted)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 1 · Welcome

struct WelcomeStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BrandMarkView(size: 40).padding(.bottom, 14).obReveal(0)
            Text("Hear the question.\nSee the answer.").obTitle(28).obReveal(1)
            OBSubtitle(text: "Meeting Flow listens to your call and shows a suggested answer on your screen.")
                .padding(.top, 10).obReveal(2)
            VStack(alignment: .leading, spacing: 14) {
                tick("Works over Zoom, Meet and Teams")
                tick("Hidden from screen shares in Stealth Mode")
                tick("Setup takes about a minute")
            }
            .padding(.top, 22).obReveal(3)
        }
    }

    private func tick(_ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(OB.muted).frame(width: 16)
            Text(text).font(.system(size: 13)).foregroundStyle(OB.fg).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 2 · Use case

struct UseCaseStep: View {
    @Binding var useCaseRaw: String
    @Binding var role: String
    @Binding var experience: String
    @Binding var customRole: String
    @Binding var outputLanguage: String
    @Binding var audioLanguage: String
    @Binding var fineTuneOpen: Bool

    private static let roles = ["Software Engineer", "Product Manager", "Data", "Design", "Finance", "Marketing", "Sales", "Other"]
    private static let experiences = ["0–1", "1–3", "3–5", "5–8", "8–12", "12+"]
    private var useCase: OnboardingUseCase? { OnboardingUseCase(rawValue: useCaseRaw) }
    private var languages: [String] { SupportedLanguage.all.map(\.displayName) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What will you use it for?").obTitle(24).obReveal(0)
            OBSubtitle(text: "Answers are written to suit it. You can change it later.").padding(.top, 8).obReveal(1)

            VStack(spacing: 7) {
                ForEach(Array(OnboardingUseCase.allCases.enumerated()), id: \.element) { index, option in
                    UseCaseRow(option: option, selected: useCase == option) {
                        withAnimation(OB.ease(0.2)) {
                            useCaseRaw = option.rawValue
                            if option != .interview { role = ""; experience = ""; customRole = "" }
                        }
                    }
                    .obReveal(index + 2)
                }
            }
            .padding(.top, 18)

            Button {
                withAnimation(reduceMotion ? nil : OB.ease(0.26)) { fineTuneOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("Role and languages").foregroundStyle(OB.muted)
                    Text("optional").foregroundStyle(OB.faint)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(OB.muted)
                        .rotationEffect(.degrees(fineTuneOpen ? 180 : 0))
                }
                .font(.system(size: 12.5, weight: .medium))
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(OBPressStyle())
            .padding(.top, 14).obReveal(6)
            .accessibilityValue(fineTuneOpen ? "Expanded" : "Collapsed")

            if fineTuneOpen {
                fineTune
                    .padding(.top, 4)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -4)))
            }
        }
    }

    private var fineTune: some View {
        VStack(alignment: .leading, spacing: 0) {
            if useCase == .interview {
                label("Role")
                FlowLayout(spacing: 6, alignment: .leading) {
                    ForEach(Self.roles, id: \.self) { option in
                        OBChip(title: option, selected: role == option) { role = role == option ? "" : option }
                    }
                }
                if role == "Other" {
                    TextField("Your role", text: $customRole)
                        .textFieldStyle(.plain).font(.system(size: 13))
                        .padding(.horizontal, 12).frame(height: 36)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(OB.line2, lineWidth: 1))
                        .padding(.top, 8)
                        .accessibilityLabel("Your role")
                }
                label("Years in this role")
                HStack(spacing: 0) {
                    ForEach(Self.experiences, id: \.self) { option in
                        Button { experience = experience == option ? "" : option } label: {
                            Text(option).font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(experience == option ? OB.bg : OB.muted)
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(experience == option ? OB.fg : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(OBPressStyle())
                        .accessibilityLabel("\(option) years")
                        .accessibilityAddTraits(experience == option ? .isSelected : [])
                    }
                }
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(OB.line2, lineWidth: 1))
            }
            label("Languages")
            HStack(spacing: 8) {
                OBMenu(title: "Answers in", selection: $outputLanguage, options: languages)
                OBMenu(title: "I hear", selection: $audioLanguage, options: [WhisperModelResolver.automaticLanguageDisplayName] + languages)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(OB.muted).padding(.top, 12).padding(.bottom, 6)
    }
}

private struct UseCaseRow: View {
    let option: OnboardingUseCase
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: option.symbol).font(.system(size: 14, weight: .regular)).foregroundStyle(selected ? OB.fg : OB.muted).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(OB.fg)
                    Text(option.detail).font(.system(size: 11.5)).foregroundStyle(OB.muted)
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().strokeBorder(selected ? OB.accent : OB.line2, lineWidth: 1.5)
                    Circle().fill(OB.accent).padding(4).scaleEffect(selected ? 1 : 0.5).opacity(selected ? 1 : 0)
                }
                .frame(width: 18, height: 18)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? OB.rowHi : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? OB.line2 : OB.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(OBPressStyle(scale: 0.985))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct OBChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? OB.bg : OB.fg)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(Capsule().fill(selected ? OB.fg : Color.clear))
                .overlay(Capsule().strokeBorder(selected ? OB.fg : OB.line2, lineWidth: 1))
        }
        .buttonStyle(OBPressStyle(scale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct OBMenu: View {
    let title: String
    @Binding var selection: String
    let options: [String]

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in Button(option) { selection = option } }
        } label: {
            HStack(spacing: 6) {
                Text(selection).lineLimit(1).font(.system(size: 13, weight: .medium)).foregroundStyle(OB.fg)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(OB.faint)
            }
            .padding(.horizontal, 11).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 10).fill(OB.row))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(OB.line2, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel("\(title): \(selection)")
    }
}

// MARK: - 3 · Access

/// The two permissions the app cannot work without, asked for one at a time.
/// Every state says what to do next: ask, open System Settings, or relaunch.
struct AccessStep: View {
    let permissions: OnboardingPermissions
    let isActive: Bool

    @StateObject private var meter = MicrophoneTestMeter()
    @State private var bars = [Float](repeating: 0, count: 22)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Allow mic and screen").obTitle(24).obReveal(0)
            OBSubtitle(text: "macOS asks for each one. Meeting Flow listens only during a meeting.")
                .padding(.top, 8).obReveal(1)

            VStack(spacing: 0) {
                micRow
                OBHairline()
                screenRow
            }
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(OB.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.top, 22).obReveal(2)
        }
        .onAppear { syncMeter() }
        .onDisappear { meter.stop() }
        .onChange(of: permissions.micGranted) { _, _ in syncMeter() }
        .onChange(of: isActive) { _, _ in syncMeter() }
        .onChange(of: meter.isRunning) { _, running in if !running { syncMeter() } }
        .onChange(of: meter.level) { _, level in
            bars.removeFirst(); bars.append(level)
        }
    }

    private func syncMeter() {
        if permissions.micGranted && isActive { if !meter.isRunning { meter.start() } } else { meter.stop() }
    }

    private var micRow: some View {
        let granted = permissions.micGranted
        let detail: String
        if granted { detail = "Allowed. Say something to test it." }
        else if permissions.microphoneStatus == .restricted { detail = "Blocked on this Mac by Screen Time or an administrator." }
        else if permissions.microphoneNeedsSettings { detail = "Off. Turn it on in System Settings." }
        else { detail = "Lets Meeting Flow hear you." }

        return AccessRow(title: "Microphone", detail: detail, isOn: granted, isBusy: permissions.isCheckingMic,
                         current: permissions.nextPending == .microphone, showsAppIcon: true) {
            Task { await permissions.requestMicrophone() }
        } extra: {
            if granted {
                LevelBars(levels: bars, active: meter.heardSpeech)
            } else if permissions.microphoneNeedsSettings && permissions.microphoneStatus != .restricted {
                Button("Open System Settings") { permissions.openSettingsPane(for: .microphone) }
                    .buttonStyle(OBLinkStyle())
            }
        }
    }

    /// One row for the two macOS grants behind it. It reads "Allowed" only once
    /// Screen Recording and System Audio Recording are both on, so it can never
    /// disagree with what starting a meeting checks.
    private var screenRow: some View {
        let granted = permissions.speakerGranted
        let screenWaiting = permissions.screenAwaitingSettings
        let audioOff = permissions.screenGranted && permissions.systemAudioNeedsSettings
        let detail: String
        if granted { detail = "Allowed." }
        else if audioOff { detail = "System audio recording is off. Turn it on for Meeting Flow in System Settings." }
        else if screenWaiting { detail = "Turn it on in System Settings, then come back." }
        else if permissions.screenGranted { detail = "Last step: allow Meeting Flow to record system audio." }
        else { detail = "Hears the other people on your call and reads shared screens." }

        return AccessRow(title: "Screen & system audio", detail: detail, isOn: granted,
                         isBusy: permissions.isCheckingScreen || permissions.isCheckingSystemAudio,
                         current: permissions.nextPending == .screenRecording || permissions.nextPending == .systemAudio,
                         showsAppIcon: true) {
            if permissions.screenGranted { Task { await permissions.requestSystemAudio() } }
            else { permissions.requestScreen() }
        } extra: {
            if !granted && (screenWaiting || audioOff) {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Open System Settings") { permissions.openSettingsPane(for: audioOff ? .systemAudio : .screenRecording) }
                        .buttonStyle(OBLinkStyle())
                    if screenWaiting && !audioOff {
                        Button("Relaunch") { permissions.showRestartGuidance = true }
                            .buttonStyle(OBLinkStyle())
                    }
                }
            }
        }
    }
}

private struct AccessRow<Extra: View>: View {
    let title: String
    let detail: String
    let isOn: Bool
    let isBusy: Bool
    let current: Bool
    /// Shows Meeting Flow's own icon, so the row reads as "this app asks for this".
    var showsAppIcon = false
    let action: () -> Void
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if showsAppIcon { AppTileView(size: 34).padding(.top, 1) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(OB.fg)
                Text(detail).font(.system(size: 12)).foregroundStyle(OB.muted)
                    .fixedSize(horizontal: false, vertical: true)
                extra().padding(.top, 5)
            }
            Spacer(minLength: 0)
            OBSwitch(isOn: isOn, isBusy: isBusy, label: title, action: action).padding(.top, 2)
        }
        .padding(16)
        .background(current && !isOn ? OB.row : Color.clear)
        .animation(OB.ease(0.25), value: isOn)
    }
}

struct OBLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(OB.fg)
            .underline(true, color: OB.line2)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct LevelBars: View {
    let levels: [Float]
    let active: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(levels[index] > 0.5 ? OB.fg : OB.line2)
                    .frame(width: 3, height: 4 + CGFloat(min(max(levels[index], 0), 1)) * 14)
            }
        }
        .frame(height: 18, alignment: .bottom)
        .animation(.linear(duration: 0.08), value: levels)
        .accessibilityHidden(true)
    }
}

// MARK: - 4 · Account

struct AccountStep: View {
    let signedIn: Bool
    let user: SupabaseUser?
    let reduceMotion: Bool

    var body: some View {
        if signedIn {
            VStack(alignment: .leading, spacing: 8) {
                Text("You're signed in").obTitle(24)
                OBSubtitle(text: "Your setup is saved.")
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text("Sign in or sign up").obTitle(24).obReveal(0)
                OBSubtitle(text: "You need an account to get answers.")
                    .padding(.top, 8).obReveal(1)
                AuthFormCard()
                    .padding(.top, 18).obReveal(2)
            }
        }
    }
}

// MARK: - 5 · Ready

struct ReadyStep: View {
    let permissions: OnboardingPermissions
    let keysDown: Bool
    let presses: Int
    let transcriptVisible: Bool
    let pressShortcut: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Try the shortcut").obTitle(24).obReveal(0)
            OBSubtitle(text: "Press it now to open and close the live transcript, as you will during a call.")
                .padding(.top, 8).obReveal(1)

            // A practice pad: the real keys, and a line that confirms what just happened.
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    ForEach(Array(OnboardingFlowPolicy.keyCaps(from: ShortcutCatalog.label("toggle")).enumerated()), id: \.offset) { index, cap in
                        if index > 0 { Text("+").font(.system(size: 13)).foregroundStyle(OB.faint) }
                        Button(action: pressShortcut) {
                            Text(cap)
                                .font(.system(size: cap.count > 1 ? 14 : 17, weight: .semibold))
                                .foregroundStyle(keysDown ? Color.white : OB.fg)
                                .frame(minWidth: cap.count > 1 ? 92 : 56, minHeight: 52)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(keysDown ? OB.accent : OB.card))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(keysDown ? OB.accent : OB.line2, lineWidth: 1))
                                .shadow(color: .black.opacity(keysDown ? 0 : 0.12), radius: 0, y: keysDown ? 0 : 2)
                                .offset(y: keysDown ? 2 : 0)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(cap)
                    }
                }
                .animation(.easeOut(duration: 0.08), value: keysDown)

                HStack(spacing: 8) {
                    Image(systemName: presses == 0 ? "keyboard" : "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(presses == 0 ? OB.faint : OB.ok)
                    Text(presses == 0 ? "Waiting for you to press it" : (transcriptVisible ? "Transcript open" : "Transcript closed. Press again to open it"))
                        .font(.system(size: 12)).foregroundStyle(presses == 0 ? OB.muted : OB.fg)
                }
                .transaction { $0.animation = nil }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(OB.row))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(OB.line, lineWidth: 1))
            .padding(.top, 20).obReveal(2)

            VStack(spacing: 6) {
                check(title: "Microphone", ok: permissions.micGranted,
                      missingText: permissions.microphoneNeedsSettings ? "Off in System Settings" : "Not allowed yet") {
                    if permissions.microphoneNeedsSettings { permissions.openSettingsPane(for: .microphone) }
                    else { Task { await permissions.requestMicrophone() } }
                }
                check(title: "Screen & system audio", ok: permissions.speakerGranted,
                      missingText: permissions.screenAwaitingSettings || permissions.systemAudioNeedsSettings ? "Off in System Settings" : "Not allowed yet") {
                    if permissions.screenGranted {
                        if permissions.systemAudioNeedsSettings { permissions.openSettingsPane(for: .systemAudio) }
                        else { Task { await permissions.requestSystemAudio() } }
                    } else if permissions.screenAwaitingSettings { permissions.openSettingsPane(for: .screenRecording) }
                    else { permissions.requestScreen() }
                }
            }
            .padding(.top, 14).obReveal(3)
        }
    }

    private func check(title: String, ok: Bool, missingText: String, fix: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Circle().fill(ok ? OB.ok : OB.faint).frame(width: 7, height: 7)
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OB.fg)
            Text(ok ? "Allowed" : missingText).font(.system(size: 12)).foregroundStyle(OB.muted)
            Spacer()
            if !ok { Button("Fix", action: fix).buttonStyle(OBLinkStyle()) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(OB.line, lineWidth: 1))
        .animation(OB.ease(0.2), value: ok)
    }
}
