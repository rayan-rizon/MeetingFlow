import SwiftUI

struct AuthLogoView: View {
    var body: some View {
        ZStack {
            // Solid premium orange circle
            Circle()
                .fill(Color(red: 1.0, green: 0.62, blue: 0.04))
                .frame(width: 56, height: 56)
            
            // Dark waveform icon cut out
            Image(systemName: "waveform")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(Color(red: 0.05, green: 0.05, blue: 0.08)) // Dark navy/black
        }
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        AuthLogoView()
    }
}
