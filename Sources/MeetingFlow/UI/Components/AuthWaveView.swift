import SwiftUI

/// Animated "liquid flow" wave matching the reference design.
struct AuthWaveView: View {
    @State private var phase: CGFloat = 0
    
    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                guard size.width.isFinite, size.height.isFinite,
                      size.width > 1, size.height > 1 else { return }
                let time = timeline.date.timeIntervalSinceReferenceDate
                let width = size.width
                let height = size.height
                
                // Draw the wave at the bottom
                var path = Path()
                path.move(to: CGPoint(x: 0, y: height))
                
                let waveHeight: CGFloat = 40
                let baseHeight = height - 100
                
                for x in stride(from: 0, to: width + 5, by: 5) {
                    let relativeX = x / width
                    let sine = sin(Double(relativeX) * 2 * .pi + time * 0.5)
                    let y = baseHeight + sine * waveHeight
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                
                path.addLine(to: CGPoint(x: width, y: height))
                path.addLine(to: CGPoint(x: 0, y: height))
                path.closeSubpath()
                
                context.fill(
                    path,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 1.0, green: 0.75, blue: 0.0, opacity: 0.15),
                            Color(red: 1.0, green: 0.75, blue: 0.0, opacity: 0.02),
                            .clear
                        ]),
                        startPoint: CGPoint(x: width / 2, y: baseHeight - 40),
                        endPoint: CGPoint(x: width / 2, y: height)
                    )
                )
                
                context.addFilter(.blur(radius: 40))
                context.fill(path, with: .color(Color(red: 1.0, green: 0.75, blue: 0.0, opacity: 0.05)))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        AuthWaveView()
    }
}
