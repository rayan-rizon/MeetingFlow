import AppKit
import Combine

// MARK: - StealthWindowSweeper

/// Keeps every window this process puts on screen out of screen capture while
/// stealth is on — not only the ones Meeting Flow builds itself.
///
/// The overlay, Settings and our own panels set `sharingType` themselves. A
/// window AppKit or SwiftUI creates for us does not: the file picker behind the
/// résumé upload (`.fileImporter`), an alert, a sheet, a tooltip panel. Each is
/// a separate window with default capture visibility, so it showed up in a
/// screen share while the overlay beside it stayed hidden.
///
/// This is a sweep, not a hook: it runs whenever a window becomes visible, key
/// or main, when the app activates, and on a short tick while stealth is on,
/// and marks every window it finds. Windows it changed are put back to
/// `.readOnly` when stealth is switched off; windows that manage their own
/// sharing are left to themselves.
///
/// Menus and the menu-bar extra are drawn by the system, not as `NSWindow`s
/// this process owns, and are out of reach here.
@MainActor
final class StealthWindowSweeper {
    static let shared = StealthWindowSweeper()

    /// Backstop for a window that appears without any notification we watch.
    nonisolated static let tickInterval: TimeInterval = 0.25

    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    /// Windows this sweeper excluded, to restore when stealth turns off.
    private let excludedBySweep = NSHashTable<NSWindow>.weakObjects()
    private(set) var isActive = false

    func start() {
        guard cancellables.isEmpty else { return }
        UserDefaults.standard.publisher(for: \.isStealthMode)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isOn in self?.setActive(isOn) }
            .store(in: &cancellables)
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            observeWindowEvents()
            timer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { _ in
                MainActor.assumeIsolated { StealthWindowSweeper.shared.sweep() }
            }
            sweep()
        } else {
            timer?.invalidate()
            timer = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            Self.restore(excludedBySweep)
        }
    }

    func sweep() {
        guard isActive else { return }
        let changed = Self.exclude(NSApp.windows, recordingIn: excludedBySweep)
        if changed > 0 {
            AppLogger.app.info("🫥 Stealth sweep excluded \(changed, privacy: .public) window(s) from capture")
        }
    }

    private func observeWindowEvents() {
        let names: [Notification.Name] = [
            // Fires when a window is ordered on screen, which is the moment a
            // picker or alert would first be captured.
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSApplication.didBecomeActiveNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { StealthWindowSweeper.shared.sweep() }
            }
        }
    }

    /// Mark each window not already excluded, and remember the ones changed.
    /// Returns how many were changed.
    @discardableResult
    static func exclude(_ windows: [NSWindow], recordingIn changed: NSHashTable<NSWindow>) -> Int {
        var count = 0
        for window in windows where window.sharingType != .none && !isSystemOwned(window) {
            window.sharingType = .none
            // Count only a change that took; a window the system resets would
            // otherwise be "excluded" again on every tick.
            guard window.sharingType == .none else { continue }
            changed.add(window)
            count += 1
        }
        return count
    }

    /// The menu-bar extra's windows belong to the status bar: AppKit puts their
    /// sharing back on every redraw, and the menu bar is part of the screen
    /// anyway.
    static func isSystemOwned(_ window: NSWindow) -> Bool {
        String(describing: type(of: window)).contains("StatusBarWindow")
    }

    static func restore(_ changed: NSHashTable<NSWindow>) {
        for window in changed.allObjects where window.sharingType == .none {
            window.sharingType = .readOnly
        }
        changed.removeAllObjects()
    }
}
