import SwiftUI

struct GoogleLogoView: View {
    var size: CGFloat = 16
    
    var body: some View {
        Canvas { context, size in
            let scale = size.width / 18.0
            
            // Blue Path
            var bluePath = Path()
            bluePath.move(to: CGPoint(x: 17.64, y: 9.2))
            bluePath.addCurve(to: CGPoint(x: 17.476, y: 7.36), control1: CGPoint(x: 17.64, y: 8.563), control2: CGPoint(x: 17.583, y: 7.949))
            bluePath.addLine(to: CGPoint(x: 9, y: 7.36))
            bluePath.addLine(to: CGPoint(x: 9, y: 10.841))
            bluePath.addLine(to: CGPoint(x: 13.844, y: 10.841))
            bluePath.addCurve(to: CGPoint(x: 12.048, y: 13.558), control1: CGPoint(x: 13.635, y: 11.966), control2: CGPoint(x: 13.001, y: 12.919))
            bluePath.addLine(to: CGPoint(x: 12.048, y: 15.816))
            bluePath.addLine(to: CGPoint(x: 14.956, y: 15.816))
            bluePath.addCurve(to: CGPoint(x: 17.64, y: 9.2), control1: CGPoint(x: 16.658, y: 14.249), control2: CGPoint(x: 17.64, y: 11.942))
            context.fill(bluePath.applying(CGAffineTransform(scaleX: scale, y: scale)), with: .color(Color(red: 0.259, green: 0.522, blue: 0.957)))
            
            // Green Path
            var greenPath = Path()
            greenPath.move(to: CGPoint(x: 9, y: 18))
            greenPath.addCurve(to: CGPoint(x: 14.956, y: 15.816), control1: CGPoint(x: 11.43, y: 18), control2: CGPoint(x: 13.467, y: 17.194))
            greenPath.addLine(to: CGPoint(x: 12.048, y: 13.558))
            greenPath.addCurve(to: CGPoint(x: 9, y: 14.418), control1: CGPoint(x: 11.242, y: 14.098), control2: CGPoint(x: 10.211, y: 14.418))
            greenPath.addCurve(to: CGPoint(x: 3.964, y: 10.707), control1: CGPoint(x: 6.656, y: 14.418), control2: CGPoint(x: 4.672, y: 12.834))
            greenPath.addLine(to: CGPoint(x: 0.957, y: 13.039))
            greenPath.addCurve(to: CGPoint(x: 9, y: 18), control1: CGPoint(x: 2.394, y: 15.862), control2: CGPoint(x: 5.524, y: 18))
            context.fill(greenPath.applying(CGAffineTransform(scaleX: scale, y: scale)), with: .color(Color(red: 0.204, green: 0.659, blue: 0.325)))
            
            // Yellow Path
            var yellowPath = Path()
            yellowPath.move(to: CGPoint(x: 3.964, y: 10.706))
            yellowPath.addCurve(to: CGPoint(x: 3.682, y: 9), control1: CGPoint(x: 3.784, y: 10.166), control2: CGPoint(x: 3.682, y: 9.589))
            yellowPath.addCurve(to: CGPoint(x: 3.964, y: 7.294), control1: CGPoint(x: 3.682, y: 8.411), control2: CGPoint(x: 3.784, y: 7.834))
            yellowPath.addLine(to: CGPoint(x: 0.957, y: 4.962))
            yellowPath.addCurve(to: CGPoint(x: 0, y: 9), control1: CGPoint(x: 0.347, y: 6.177), control2: CGPoint(x: 0, y: 7.548))
            yellowPath.addCurve(to: CGPoint(x: 0.957, y: 13.038), control1: CGPoint(x: 0, y: 10.452), control2: CGPoint(x: 0.347, y: 11.823))
            yellowPath.addLine(to: CGPoint(x: 3.964, y: 10.706))
            context.fill(yellowPath.applying(CGAffineTransform(scaleX: scale, y: scale)), with: .color(Color(red: 0.984, green: 0.737, blue: 0.02)))
            
            // Red Path
            var redPath = Path()
            redPath.move(to: CGPoint(x: 9, y: 3.58))
            redPath.addCurve(to: CGPoint(x: 12.44, y: 4.925), control1: CGPoint(x: 10.321, y: 3.58), control2: CGPoint(x: 11.508, y: 4.034))
            redPath.addLine(to: CGPoint(x: 15.022, y: 2.345))
            redPath.addCurve(to: CGPoint(x: 9, y: 0), control1: CGPoint(x: 13.463, y: 0.891), control2: CGPoint(x: 11.426, y: 0))
            redPath.addCurve(to: CGPoint(x: 0.957, y: 4.962), control1: CGPoint(x: 5.483, y: 0), control2: CGPoint(x: 2.443, y: 2.017))
            redPath.addLine(to: CGPoint(x: 3.964, y: 7.294))
            redPath.addCurve(to: CGPoint(x: 9, y: 3.58), control1: CGPoint(x: 4.672, y: 5.167), control2: CGPoint(x: 6.656, y: 3.58))
            context.fill(redPath.applying(CGAffineTransform(scaleX: scale, y: scale)), with: .color(Color(red: 0.918, green: 0.263, blue: 0.208)))
        }
        .frame(width: size, height: size)
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        GoogleLogoView(size: 40)
    }
}
