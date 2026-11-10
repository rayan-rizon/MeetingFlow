import Foundation

/// Where the app sends people for help, release notes and legal pages.
///
/// One list, so a moved page is fixed in one place and the Settings page, the
/// menus and the support email all agree.
enum AppLinks {
    static let website = URL(string: "https://meetingflowapp.com")!
    static let download = URL(string: "https://meetingflowapp.com/download")!
    static let help = URL(string: "https://meetingflowapp.com/help")!
    static let contact = URL(string: "https://meetingflowapp.com/contact")!
    static let changelog = URL(string: "https://meetingflowapp.com/changelog")!
    static let privacy = URL(string: "https://meetingflowapp.com/privacy")!
    static let terms = URL(string: "https://meetingflowapp.com/terms")!
    static let supportEmail = "support@meetingflowapp.com"

    /// A support email pre-filled with the facts support asks for first, so the
    /// first reply is not "which version are you on?". Contains no account,
    /// transcript or profile data.
    static func supportEmailURL(diagnostics: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: "Meeting Flow support request"),
            URLQueryItem(
                name: "body",
                value: "Hi Meeting Flow team,\n\n(Describe what happened here.)\n\n— Diagnostics —\n\(diagnostics)\n"
            ),
        ]
        return components.url
    }
}

/// App and system facts for the About page and support requests.
enum AppDiagnostics {
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    static var versionDescription: String { "Version \(appVersion) (\(buildNumber))" }

    static func summary(
        version: String = appVersion,
        build: String = buildNumber,
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        architecture: String = machineArchitecture,
        routing: String = UserDefaults.standard.string(forKey: "transcriptionRoutingMode") ?? TranscriptionRoutingMode.defaultMode.rawValue,
        engine: String = UserDefaults.standard.string(forKey: "transcriptionEngine") ?? TranscriptionEngine.defaultEngine.rawValue,
        updatesEnabled: Bool = UpdateService.isConfigured
    ) -> String {
        [
            "Meeting Flow \(version) (\(build))",
            "macOS \(osVersion) · \(architecture)",
            "Transcription: \(routing) / \(engine)",
            "Updates: \(updatesEnabled ? "on" : "off")",
        ].joined(separator: "\n")
    }

    private static var machineArchitecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }
}
