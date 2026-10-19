import AppKit
import SwiftUI

/// Version, updates and help in one place: what is installed, whether it is
/// current, and the fastest way to reach someone when something is wrong.
public struct AboutSupportView: View {
    @ObservedObject private var updates = UpdateService.shared
    @State private var copiedDiagnostics = false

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
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(updateHeadline)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(updates.availableVersion == nil ? Color.primary : Color.statusInfo)
                    Text(updateDetail)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.settingsSecondary)
                }
                Spacer()
                Button(updates.availableVersion == nil ? "Check for Updates" : "Install Update") {
                    updates.checkForUpdates(nil)
                }
                .buttonStyle(.pill)
            }

            if updates.isEnabled {
                Divider().opacity(0.4)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Check automatically")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Looks for new versions in the background and installs them when you quit.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                    Spacer()
                    Toggle("Check automatically", isOn: Binding(
                        get: { updates.automaticallyChecks },
                        set: { updates.automaticallyChecks = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    private var updateHeadline: String {
        if let version = updates.availableVersion { return "Version \(version) is available" }
        return updates.isEnabled ? "You’re up to date" : "Updates come with the installed release"
    }

    private var updateDetail: String {
        guard updates.isEnabled else {
            return "This build can’t update itself. Download the latest version from meetingflowapp.com."
        }
        guard let last = updates.lastCheckDate else { return "Not checked yet this session." }
        return "Last checked \(last.formatted(.relative(presentation: .named)))."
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
