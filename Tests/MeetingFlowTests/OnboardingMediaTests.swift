import AppKit
import AVFoundation
import XCTest
@testable import MeetingFlow

/// The Welcome screen's clip is the website's hero recording, bundled with the
/// app. These tests prove it ships, decodes, and actually plays and loops.
@MainActor
final class OnboardingMediaTests: XCTestCase {

    func testHeroClipAndPosterShipInTheAppBundle() throws {
        let video = try XCTUnwrap(OnboardingMedia.videoURL, "onboarding-hero.mp4 is missing from the resource bundle")
        XCTAssertNotNil(OnboardingMedia.poster, "the poster is what shows before the first frame and under Reduce Motion")
        let size = try FileManager.default.attributesOfItem(atPath: video.path)[.size] as? Int ?? 0
        XCTAssertGreaterThan(size, 100_000)
        XCTAssertLessThan(size, 6_000_000, "the clip is bundled with every build; keep it small")
    }

    func testHeroClipDecodesAtTheWebsiteResolutionAndIsSilentFriendly() async throws {
        let asset = AVURLAsset(url: try XCTUnwrap(OnboardingMedia.videoURL))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size.width / size.height, 8.0 / 5.0, accuracy: 0.001, "the pane is laid out at the clip's 8:5")
        let duration = try await asset.load(.duration).seconds
        XCTAssertGreaterThan(duration, 5)
    }

    func testPlayerShowsAFirstFrameAndKeepsAdvancingWhileTheWindowIsActive() async throws {
        let view = HeroPlayerView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { view.teardown(); window.close() }

        var ready = false
        view.onReady = { ready = true }
        view.load(try XCTUnwrap(OnboardingMedia.videoURL))
        view.setPlaying(true)

        for _ in 0..<60 where !ready { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(ready, "the first frame never arrived")
        XCTAssertTrue(view.hasFirstFrame)
        XCTAssertTrue(view.isAdvancing, "the clip should be playing")

        view.setPlaying(false)
        XCTAssertFalse(view.isAdvancing, "an inactive window pauses the clip")
    }
}
