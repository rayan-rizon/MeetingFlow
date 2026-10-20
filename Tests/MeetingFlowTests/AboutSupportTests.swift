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

    func testAppcastNewestIsTheHighestBuildNotTheFirstEntry() throws {
        let feed = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>MeetingFlow</title>
        <item><title>1.0.1-beta.4</title><sparkle:version>377</sparkle:version><sparkle:shortVersionString>1.0.1-beta.4</sparkle:shortVersionString></item>
        <item><title>1.0.1-beta.5</title><sparkle:version>378</sparkle:version><sparkle:shortVersionString>1.0.1-beta.5</sparkle:shortVersionString></item>
        <item><title>1.0.0</title><sparkle:version>257</sparkle:version></item>
        </channel></rss>
        """
        let release = try XCTUnwrap(AppcastRelease.newest(inAppcast: Data(feed.utf8)))
        XCTAssertEqual(release, AppcastRelease(version: "1.0.1-beta.5", build: 378))
        XCTAssertNil(AppcastRelease.newest(inAppcast: Data("not xml".utf8)))
    }

    func testStableAndDevelopmentBuildsFollowStableFeedAndBetaFollowsBeta() {
        XCTAssertEqual(UpdateService.feedURLs(forVersion: "1.0.0"), [UpdateService.stableFeedURL])
        XCTAssertEqual(UpdateService.feedURLs(forVersion: "1.0.1-beta.5"), [UpdateService.betaFeedURL])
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
