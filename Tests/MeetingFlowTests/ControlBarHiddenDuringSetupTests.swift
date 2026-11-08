import AppKit
import XCTest
@testable import MeetingFlow

/// The floating control bar must not appear while setup is running; the setup
/// window previews it instead. Every route that orders the panel front is covered
/// by the panel itself refusing until `onboardingComplete` is set.
@MainActor
final class ControlBarHiddenDuringSetupTests: XCTestCase {

    func testControlBarStaysOffScreenUntilSetupIsComplete() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "onboardingComplete")
        defer {
            if let saved { defaults.set(saved, forKey: "onboardingComplete") }
            else { defaults.removeObject(forKey: "onboardingComplete") }
        }
        defaults.set(false, forKey: "onboardingComplete")

        let controller = UnifiedWindowController.shared
        controller.setup()
        controller.show()
        controller.setInteractionEnabled(true)
        controller.showTranscript()
        XCTAssertEqual(controller.runtimeSnapshot?.isVisible, false, "no control bar during setup")

        defaults.set(true, forKey: "onboardingComplete")
        controller.show()
        XCTAssertEqual(controller.runtimeSnapshot?.isVisible, true, "control bar appears once setup is complete")
        controller.setInteractionEnabled(false)
    }
}
