import SwiftUI

/// The four-square Microsoft mark, for "Sign in with Microsoft" style buttons.
struct MicrosoftLogoView: View {
    var size: CGFloat = 16

    var body: some View {
        let gap = size * 0.08
        let tile = (size - gap) / 2
        VStack(spacing: gap) {
            HStack(spacing: gap) {
                Rectangle().fill(Color(red: 0xF2 / 255, green: 0x50 / 255, blue: 0x22 / 255)).frame(width: tile, height: tile)
                Rectangle().fill(Color(red: 0x7F / 255, green: 0xBA / 255, blue: 0x00 / 255)).frame(width: tile, height: tile)
            }
            HStack(spacing: gap) {
                Rectangle().fill(Color(red: 0x00 / 255, green: 0xA4 / 255, blue: 0xEF / 255)).frame(width: tile, height: tile)
                Rectangle().fill(Color(red: 0xFF / 255, green: 0xB9 / 255, blue: 0x00 / 255)).frame(width: tile, height: tile)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
