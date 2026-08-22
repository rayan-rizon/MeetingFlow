import SwiftUI

extension Color {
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
                ? .white.withAlphaComponent(0.05)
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

    /// Brand primary color — matches website vibrant orange #ff5500
    static var brandOrange: Color {
        Color(red: 0xFF/255.0, green: 0x55/255.0, blue: 0x00/255.0)
    }
}

extension ShapeStyle where Self == Color {
    static var brandOrange: Color { .brandOrange }
}
