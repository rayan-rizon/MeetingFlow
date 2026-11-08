#if DEBUG || ONBOARDING_DRIVER
import AppKit

/// Drives the setup window like a person would, for scripted checks of the real
/// app (`meetingflow://onboarding?reset=1&do=return,use:meeting,return`). It
/// is compiled only into debug builds and into release builds made with
/// `-Xswiftc -DONBOARDING_DRIVER`; shipped builds do not contain it.
///
/// `reset=1` starts a first launch; `do=` is a list run one action a second:
/// `return` presses the default button, `use:<case>` picks a use case,
/// `size:WxH` resizes the window, `appearance:dark|light` switches the look.
@MainActor
enum OnboardingDriver {
    static func run(_ url: URL) {
        func query(_ name: String) -> String? {
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
        }
        let steps = (query("do") ?? "").split(separator: ",").map(String.init)
        if query("reset") == "1" {
            let defaults = UserDefaults.standard
            for key in ["onboardingComplete", "onboardingAuthSkipped", OnboardingFlowPolicy.stepKey, OnboardingFlowPolicy.useCaseKey] {
                defaults.removeObject(forKey: key)
            }
            (NSApp.delegate as? AppDelegate)?.showOnboarding()
            AppLogger.app.info("ONBOARDING reset, window shown")
        }
        Task { @MainActor in
            for step in steps {
                try? await Task.sleep(for: .seconds(1.2))
                let window = NSApp.windows.first { $0.title == "Welcome to Meeting Flow" }
                if step.hasPrefix("appearance:") {
                    NSApp.appearance = NSAppearance(named: step.hasSuffix("dark") ? .darkAqua : .aqua)
                } else if step.hasPrefix("size:") {
                    let parts = step.dropFirst(5).split(separator: "x").compactMap { Double($0) }
                    if parts.count == 2, let window {
                        var frame = window.frame
                        frame.size = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: parts[0], height: parts[1])).size
                        window.setFrame(frame, display: true)
                    }
                } else if step.hasPrefix("use:") {
                    UserDefaults.standard.set(String(step.dropFirst(4)), forKey: OnboardingFlowPolicy.useCaseKey)
                } else if step == "return", let window {
                    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
                    let handled = event.map { window.performKeyEquivalent(with: $0) } ?? false
                    AppLogger.app.info("ONBOARDING return handled=\(handled, privacy: .public) step=\(UserDefaults.standard.integer(forKey: OnboardingFlowPolicy.stepKey), privacy: .public)")
                }
                AppLogger.app.info("ONBOARDING did \(step, privacy: .public)")
            }
            AppLogger.app.info("ONBOARDING done")
        }
    }
}
#endif
