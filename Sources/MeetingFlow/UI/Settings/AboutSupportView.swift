import AppKit
import SwiftUI

/// Version, updates and help in one place: what is installed, whether it is
/// current, and the fastest way to reach someone when something is wrong.
public struct AboutSupportView: View {
    @ObservedObject private var updates = UpdateService.shared
    @State private var copiedDiagnostics = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        SettingsPageSections(spacing: 24) {
            ModernSettingsSection("Meeting Flow", icon: "info.circle") {
                identity
            }

            ModernSettingsSection("Updates", icon: "arrow.triangle.2.circlepath") {
                updatesSection
            }

            ModernSettingsSection("Support", icon: "lifepreserver") {
                supportSection
            }

            ModernSettingsSection("Resources", icon: "link") {
                resourcesSection
            }
        }
    }

    // MARK: - Identity

    private var identity: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Meeting Flow")
                    .font(.system(size: 16, weight: .bold))
                Text(AppDiagnostics.versionDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.settingsSecondary)
                    .textSelection(.enabled)
                Text("© 2026 Meeting Flow")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.settingsSecondary)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Updates

    private var updatesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                // One slot: when the state changes the old text leaves upward
                // through a small blur and the new text rises in. Only the
                // state keys the swap, so "Checked 1 minute ago" ticking over
                // does not replay it.
                ZStack(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(updateHeadline)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(updates.readyVersion == nil ? Color.primary : Color.statusSuccess)
                        Text(updateDetail)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                    .id(updateStateKey)
                    .transition(reduceMotion ? .opacity : .textSwap)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(reduceMotion ? nil : OverlayMotion.swap(), value: updateStateKey)

                updateAction
            }

            if updates.isEnabled {
                Divider().opacity(0.4)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Update automatically")
                            .font(.system(size: 13, weight: .semibold))
                        Text("New versions download in the background and install when you restart.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                    Spacer()
                    Toggle("Update automatically", isOn: Binding(
                        get: { updates.automaticallyChecks },
                        set: { updates.automaticallyChecks = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    /// What the text slot is showing, without the ticking "last checked" time.
    private var updateStateKey: String {
        switch updates.state {
        case .ready(let version): "ready-\(version)"
        case .downloading(let version): "downloading-\(version)"
        case .checking: "checking"
        case .failed: "failed"
        case .idle, .upToDate: updates.latestRelease.map { "latest-\($0.version)" } ?? "idle"
        }
    }

    /// The action keeps one width through every label, so the row never
    /// shifts, and the label swaps in place. The primary "Restart to Update"
    /// arrives with a scale-and-fade instead of the neutral pill.
    @ViewBuilder private var updateAction: some View {
        ZStack {
            if updates.readyVersion != nil {
                Button("Restart to Update") { updates.restartToUpdate() }
                    .buttonStyle(.pillProminent)
                    .transition(reduceMotion ? .opacity : .badge)
            } else {
                Button { updates.checkNow() } label: {
                    HStack(spacing: 6) {
                        if updates.isBusy { UpdateSpinner() }
                        Text(updates.isBusy ? "Checking…" : "Check for Updates")
                            .id(updates.isBusy)
                            .transition(reduceMotion ? .opacity : .textSwap)
                    }
                    .animation(reduceMotion ? nil : OverlayMotion.swap(), value: updates.isBusy)
                    .frame(minWidth: 128)
                }
                .buttonStyle(.pill)
                .disabled(updates.isBusy)
                .transition(reduceMotion ? .opacity : .badge)
            }
        }
        .animation(reduceMotion ? nil : OverlayMotion.surface(0.28), value: updates.readyVersion)
    }

    private var updateHeadline: String {
        switch updates.state {
        case .ready(let version): return "Version \(version) is ready"
        case .downloading(let version): return "Downloading version \(version)…"
        case .checking: return "Checking for updates…"
        case .failed: return "Couldn’t check for updates"
        case .idle, .upToDate:
            if updates.isEnabled { return "You’re up to date" }
            if let latest = updates.latestRelease { return "Latest release is \(latest.version)" }
            return "Updates install automatically"
        }
    }

    private var updateDetail: String {
        guard updates.isEnabled else {
            switch updates.state {
            case .checking: return "Asking the update feed…"
            case .failed: return "Couldn’t reach the update feed. Check your connection."
            default:
                // Say that the click did something: the headline alone can read the same before and after.
                let checked = updates.lastCheckDate.map { "Checked \($0.formatted(.relative(presentation: .named))). " } ?? ""
                return checked + "This development build doesn’t update itself."
            }
        }
        switch updates.state {
        case .ready: return "Restart Meeting Flow to finish updating. Your settings and profiles are kept."
        case .downloading: return "It installs when you restart. Nothing to download yourself."
        case .failed: return "Check your connection. It tries again on its own."
        default:
            guard let last = updates.lastCheckDate else { return "Not checked yet this session." }
            return "Last checked \(last.formatted(.relative(presentation: .named)))."
        }
    }

    // MARK: - Support

    private var supportSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            row(
                title: "Email support",
                detail: "Opens a message to \(AppLinks.supportEmail) with your version and system details filled in.",
                button: "Email Support"
            ) {
                if let url = AppLinks.supportEmailURL(diagnostics: AppDiagnostics.summary()) {
                    NSWorkspace.shared.open(url)
                }
            }

            Divider().opacity(0.4)

            row(
                title: "Help center",
                detail: "Setup guides and answers to common questions.",
                button: "Open Help"
            ) { NSWorkspace.shared.open(AppLinks.help) }

            Divider().opacity(0.4)

            row(
                title: "Copy diagnostics",
                detail: "Version, macOS and transcription settings. No meeting content or account details.",
                button: copiedDiagnostics ? "✓ Copied" : "Copy"
            ) { copyDiagnostics() }
        }
    }

    private func row(title: String, detail: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.settingsSecondary)
            }
            Spacer()
            Button(button, action: action)
                .buttonStyle(.pill)
        }
    }

    private func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AppDiagnostics.summary(), forType: .string)
        copiedDiagnostics = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedDiagnostics = false }
    }

    // MARK: - Resources

    private var resourcesSection: some View {
        HStack(spacing: 10) {
            link("What’s New", AppLinks.changelog)
            link("Privacy Policy", AppLinks.privacy)
            link("Terms of Service", AppLinks.terms)
            link("Website", AppLinks.website)
            Spacer()
        }
    }

    private func link(_ title: String, _ url: URL) -> some View {
        Button(title) { NSWorkspace.shared.open(url) }
            .buttonStyle(.pill)
    }
}

/// A short, fast spinner for the seconds a check takes. Faster reads as the
/// check being quicker; linear, since a spinner is constant motion. A
/// `TimelineView` rather than a repeating animation, so it stops with the view.
private struct UpdateSpinner: View {
    var body: some View {
        TimelineView(.animation) { context in
            let turns = context.date.timeIntervalSinceReferenceDate / 0.8
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .semibold))
                .rotationEffect(.degrees((turns - turns.rounded(.down)) * 360))
        }
        .transition(.opacity)
        .accessibilityHidden(true)
    }
}
