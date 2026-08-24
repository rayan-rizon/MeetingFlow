import SwiftUI

extension Color {
    private static func adaptiveToken(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    /// A subtle highlight color that is white in dark mode and dark in light mode.
    static var adaptiveHighlight: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? .white.withAlphaComponent(0.08)
                : .white.withAlphaComponent(0.7)
        })
    }

    /// A background color for cards/sections that adapts to the color scheme.
    static var adaptiveBackground: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0x0D / 255.0, green: 0x0D / 255.0, blue: 0x11 / 255.0, alpha: 1)
                : .white.withAlphaComponent(0.5)
        })
    }

    /// A stroke color for borders that adapts to the color scheme.
    static var adaptiveStroke: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? .white.withAlphaComponent(0.12)
                : .black.withAlphaComponent(0.08)
        })
    }
    
    /// A color for the resize handle and other interactive highlights.
    static var adaptiveInteractive: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? .white.withAlphaComponent(0.15)
                : .black.withAlphaComponent(0.10)
        })
    }

    /// Shared opaque surfaces used by the macOS Settings window.
    static var settingsSurface: Color { Color(nsColor: .controlBackgroundColor) }
    static var settingsInset: Color { Color(nsColor: .textBackgroundColor) }
    static var settingsStroke: Color { Color(nsColor: .separatorColor) }

    /// Brand primary color — matches the web palette's vibrant orange #ff5500.
    static var brandOrange: Color {
        Color(red: 0xFF/255.0, green: 0x55/255.0, blue: 0x00/255.0)
    }

    /// Softer brand ramp stop used for highlights and gradients.
    static var brandOrangeSoft: Color {
        adaptiveToken(
            dark: NSColor(red: 0xFF/255.0, green: 0x9D/255.0, blue: 0x5C/255.0, alpha: 1),
            light: NSColor(red: 0xC4/255.0, green: 0x3C/255.0, blue: 0x00, alpha: 1)
        )
    }

    /// Semantic status colors matching the web app. These are not decorative accents.
    static var statusSuccess: Color {
        adaptiveToken(
            dark: NSColor(red: 0x34/255.0, green: 0xD3/255.0, blue: 0x99/255.0, alpha: 1),
            light: NSColor(red: 0x05/255.0, green: 0x96/255.0, blue: 0x69/255.0, alpha: 1)
        )
    }

    static var statusWarning: Color {
        adaptiveToken(
            dark: NSColor(red: 0xFB/255.0, green: 0xBF/255.0, blue: 0x24/255.0, alpha: 1),
            light: NSColor(red: 0xB4/255.0, green: 0x53/255.0, blue: 0x09/255.0, alpha: 1)
        )
    }

    static var statusDanger: Color {
        adaptiveToken(
            dark: NSColor(red: 0xF8/255.0, green: 0x71/255.0, blue: 0x71/255.0, alpha: 1),
            light: NSColor(red: 0xDC/255.0, green: 0x26/255.0, blue: 0x26/255.0, alpha: 1)
        )
    }

    /// A vibrant destructive-action / recording-stop red for prominent controls.
    static var destructiveAction: Color {
        adaptiveToken(
            dark: NSColor(red: 0xEE/255.0, green: 0x2B/255.0, blue: 0x2B/255.0, alpha: 1),
            light: NSColor(red: 0xDC/255.0, green: 0x26/255.0, blue: 0x26/255.0, alpha: 1)
        )
    }

    static var statusInfo: Color {
        adaptiveToken(
            dark: NSColor(red: 0x7D/255.0, green: 0xD3/255.0, blue: 0xFC/255.0, alpha: 1),
            light: NSColor(red: 0x03/255.0, green: 0x69/255.0, blue: 0xA1/255.0, alpha: 1)
        )
    }
}

extension ShapeStyle where Self == Color {
    static var brandOrange: Color { .brandOrange }
    static var brandOrangeSoft: Color { .brandOrangeSoft }
    static var statusSuccess: Color { .statusSuccess }
    static var statusWarning: Color { .statusWarning }
    static var statusDanger: Color { .statusDanger }
    static var destructiveAction: Color { .destructiveAction }
    static var statusInfo: Color { .statusInfo }
}
