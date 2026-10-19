import XCTest
@testable import MeetingFlow

final class AboutSupportTests: XCTestCase {
    func testDiagnosticsNameVersionSystemAndTranscriptionWithoutPersonalData() {
        let summary = AppDiagnostics.summary(
            version: "1.2.3", build: "45", osVersion: "Version 27.0", architecture: "arm64",
            routing: "cloud_quality", engine: "soniox", updatesEnabled: true
        )
        XCTAssertEqual(summary, """
        Meeting Flow 1.2.3 (45)
        macOS Version 27.0 · arm64
        Transcription: cloud_quality / soniox
        Updates: on
        """)
    }

    func testSupportEmailCarriesDiagnosticsInAMailtoLink() throws {
        let url = try XCTUnwrap(AppLinks.supportEmailURL(diagnostics: "Meeting Flow 1.0 (1)"))
        XCTAssertEqual(url.scheme, "mailto")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, AppLinks.supportEmail)
        let body = components.queryItems?.first { $0.name == "body" }?.value ?? ""
        XCTAssertTrue(body.contains("Meeting Flow 1.0 (1)"))
    }

    func testAboutIsAReachableSettingsDestination() {
        XCTAssertTrue(SettingsView.SettingsTab.settingsTabs.contains(.about))
        XCTAssertEqual(SettingsView.SettingsTab(rawValue: "About & Support"), .about)
    }
}
