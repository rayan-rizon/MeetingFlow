import SwiftUI

struct AuthLogoView: View {
    var body: some View {
        ZStack {
            // macOS-style rounded square icon
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.brandOrange, Color(red: 0.88, green: 0.52, blue: 0.0)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 56, height: 56)
                .shadow(color: Color.brandOrange.opacity(0.5), radius: 14, x: 0, y: 6)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            Image(systemName: "waveform.path")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Color.white)
                .symbolRenderingMode(.hierarchical)
        }
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        AuthLogoView()
    }
}
