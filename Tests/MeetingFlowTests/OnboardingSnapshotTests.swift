import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import MeetingFlow

/// Renders every setup screen in both palettes (Ember in dark mode, Paper in light)
/// so layout, clipping and contrast can be looked at. Writes PNGs only when
/// `ONBOARDING_SNAPSHOT_DIR` is set, so normal runs stay fast and write nothing.
@MainActor
final class OnboardingSnapshotTests: XCTestCase {

    private struct Scenario {
        let name: String
        let step: OnboardingStep
        var mic: AVAuthorizationStatus = .notDetermined
        var screen = false
        var screenRequested = false
        var useCase: OnboardingUseCase? = .interview
    }

    private let scenarios: [Scenario] = [
        Scenario(name: "1-welcome", step: .welcome),
        Scenario(name: "2-usecase", step: .useCase),
        Scenario(name: "3a-access-mic", step: .access),
        Scenario(name: "3b-access-screen", step: .access, mic: .authorized, screenRequested: true),
        Scenario(name: "3c-access-denied", step: .access, mic: .denied),
        Scenario(name: "3d-access-screen-prompt", step: .access, mic: .authorized),
        Scenario(name: "4-account", step: .account, mic: .authorized, screen: true),
        Scenario(name: "5-ready", step: .ready, mic: .authorized, screen: true),
    ]

    func testRenderEveryStepInBothAppearances() async throws {
        guard let directory = ProcessInfo.processInfo.environment["ONBOARDING_SNAPSHOT_DIR"] else {
            throw XCTSkip("Set ONBOARDING_SNAPSHOT_DIR to write onboarding screenshots.")
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        // A real stored session would skip the account screen, so render it signed out.
        let auth = SupabaseService.shared
        let wasAuthenticated = auth.isAuthenticated
        auth.isAuthenticated = false
        defer { auth.isAuthenticated = wasAuthenticated }
        let defaults = UserDefaults.standard
        let savedUseCase = defaults.string(forKey: OnboardingFlowPolicy.useCaseKey)
        defer {
            if let savedUseCase { defaults.set(savedUseCase, forKey: OnboardingFlowPolicy.useCaseKey) }
            else { defaults.removeObject(forKey: OnboardingFlowPolicy.useCaseKey) }
        }

        for (label, appearanceName) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
            for scenario in scenarios {
                if let useCase = scenario.useCase { defaults.set(useCase.rawValue, forKey: OnboardingFlowPolicy.useCaseKey) }
                let permissions = OnboardingPermissions(dependencies: .init(
                    microphoneStatus: { scenario.mic },
                    requestMicrophone: { false },
                    screenGranted: { scenario.screen },
                    requestScreen: { false },
                    screenWasRequested: { scenario.screenRequested },
                    rememberScreenRequest: {},
                    openSettings: { _ in true },
                    restart: {}
                ))
                let host = NSHostingView(rootView: OnboardingView(permissions: permissions, initialStep: scenario.step))
                let size = OnboardingView.windowContentSize
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearanceName)
                window.backgroundColor = OB.bgNS
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.orderFrontRegardless()
                defer { window.close() }

                // Let the entrance, the streamed answer and the clip's first frame settle.
                // A stored developer session restores asynchronously and would skip the account
                // screen, so keep the app signed out while the screen settles.
                let ticks = scenario.step == .welcome ? 30 : scenario.step == .account ? 14 : 42
                for _ in 0..<ticks { auth.isAuthenticated = false; try await Task.sleep(for: .milliseconds(100)) }
                host.layoutSubtreeIfNeeded()

                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    XCTFail("no bitmap for \(scenario.name)"); continue
                }
                host.cacheDisplay(in: host.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    XCTFail("no PNG for \(scenario.name)"); continue
                }
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(label)-\(scenario.name).png"))
                XCTAssertGreaterThan(png.count, 5_000, "\(label) \(scenario.name) rendered blank")
            }
        }
    }

    /// Pressing the real shortcut lights the key caps and the bar's button, hides the transcript,
    /// and fills/unfills the bar's transcript icon.
    func testPressingTheShortcutLightsTheKeysAndHidesTheTranscript() async throws {
        guard let directory = ProcessInfo.processInfo.environment["ONBOARDING_SNAPSHOT_DIR"] else {
            throw XCTSkip("Set ONBOARDING_SNAPSHOT_DIR to write onboarding screenshots.")
        }
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: OnboardingFlowPolicy.useCaseKey)
        defaults.set(OnboardingUseCase.meeting.rawValue, forKey: OnboardingFlowPolicy.useCaseKey)
        defer { if let saved { defaults.set(saved, forKey: OnboardingFlowPolicy.useCaseKey) } else { defaults.removeObject(forKey: OnboardingFlowPolicy.useCaseKey) } }
        let permissions = OnboardingPermissions(dependencies: .init(
            microphoneStatus: { .authorized }, requestMicrophone: { true }, screenGranted: { true },
            requestScreen: { true }, screenWasRequested: { true }, rememberScreenRequest: {},
            openSettings: { _ in true }, restart: {}))
        let host = NSHostingView(rootView: OnboardingView(permissions: permissions, initialStep: .ready))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: OnboardingView.windowContentSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .seconds(4))

        func snap(_ name: String) throws {
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
        }
        NotificationCenter.default.post(name: .onboardingShortcutPressed, object: nil)
        try await Task.sleep(for: .milliseconds(60))
        try snap("dark-5b-ready-pressed.png")
        try await Task.sleep(for: .milliseconds(500))
        try snap("dark-5c-ready-hidden.png")
    }
}
