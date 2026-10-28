import AppKit

/// Keeps the running Dock icon in step with macOS appearance, including on
/// systems that only read the single-appearance legacy ICNS at launch.
@MainActor
final class AppIconAppearanceController {
    private var observation: NSKeyValueObservation?
    private var overrideObservation: NSKeyValueObservation?
    private let lightIcon = AppIconAppearanceController.load("AppIconLight")
    private let darkIcon = AppIconAppearanceController.load("AppIconDark")

    func start() {
        update()
        observation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.update() }
        }
        overrideObservation = NSApp.observe(\.appearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.update() }
        }
    }

    private func update() {
        let appearance = NSApp.appearance ?? NSApp.effectiveAppearance
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if let image = dark ? darkIcon : lightIcon {
            NSApp.applicationIconImage = image
        }
    }

    private static func load(_ name: String) -> NSImage? {
        guard let url = Bundle.safeModule.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        // Match the padding of standard legacy macOS Dock icons. The source
        // already has Apple's corner mask; draw it without adding another one.
        return NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in
            image.draw(in: NSRect(x: 48, y: 48, width: 928, height: 928))
            return true
        }
    }
}
