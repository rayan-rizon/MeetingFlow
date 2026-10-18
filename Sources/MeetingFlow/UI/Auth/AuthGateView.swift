import SwiftUI

// MARK: - AuthGateView

/// Full-screen authentication gate. Users must sign in before using the app.
/// Supports email/password sign-in/sign-up and Google/Apple OAuth.
///
/// Motion is spent where it is seen once: the entrance. Logo, headline, card
/// rows and footer arrive in a short stagger on one ease-out curve, and the
/// ambient glow follows the pointer on a critically damped spring. Nothing
/// loops — a login screen that breathes keeps a timer alive for as long as the
/// window is open and pulls the eye off the form.
struct AuthGateView: View {

    /// The smallest content size at which the sign-in form, hero and footer
    /// are fully visible without scrolling. Applied to the window and the root
    /// view so SwiftUI's own sizing can never undercut it.
    static let minimumContentSize = NSSize(width: 480, height: 680)

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isVisible = false
    @State private var isSignUp = false
    @State private var pointer: UnitPoint = .init(x: 0.5, y: 0.16)
    @State private var windowSize: CGSize = Self.minimumContentSize.cgSize

    var body: some View {
        ZStack {
            background

            // The content is centred in the window when there is room and
            // scrolls when there is not (sign-up at the minimum height).
            GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 28)

                    hero
                        .padding(.bottom, 22)

                    AuthFormCard(
                        staggerEntrance: true,
                        onModeChange: { signUp in isSignUp = signUp }
                    )
                    .frame(maxWidth: 380)

                    // Real links: the policy names read as plain text with no
                    // way to open what was being agreed to.
                    Text(.init("By continuing you agree to our [Terms of Service](https://meetingflow.app/terms) and [Privacy Policy](https://meetingflow.app/privacy)."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(footerTextColor)
                        .tint(Color.brandOrangeSoft)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                        .padding(.top, 16)
                        .reveal(isVisible, index: 8, reduceMotion: reduceMotion)

                    Spacer(minLength: 28)
                }
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                .padding(.horizontal, 24)
            }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        .onContinuousHover { phase in
            guard !reduceMotion, case .active(let point) = phase else { return }
            pointer = pointer(for: point)
        }
        .onAppear { isVisible = true }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: 14) {
            AuthLogoView(size: 52)
                .scaleEffect(isVisible || reduceMotion ? 1 : 0.88)
                .blur(radius: isVisible || reduceMotion ? 0 : 6)
                .opacity(isVisible || reduceMotion ? 1 : 0)
                .animation(reduceMotion ? nil : Self.entrance(delay: 0), value: isVisible)

            // The headline follows the tab below it, so the mode change reads
            // as one event instead of a form changing under a fixed title.
            VStack(spacing: 5) {
                ZStack {
                    Text(isSignUp ? "Create your account" : "Welcome back")
                        .id(isSignUp)
                        .transition(reduceMotion ? .opacity : .textSwap)
                }
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(primaryTextColor)
                .frame(height: 30)

                ZStack {
                    Text(isSignUp
                         ? "Live answers and transcripts in your very next call."
                         : "Sign in to Meeting Flow, your AI meeting co-pilot.")
                        .id(isSignUp)
                        .transition(reduceMotion ? .opacity : .textSwap)
                }
                .font(.system(size: 13))
                .foregroundStyle(subtitleColor)
                .frame(height: 18)
            }
            .animation(reduceMotion ? nil : OverlayMotion.surface(0.28), value: isSignUp)
            .reveal(isVisible, index: 1, reduceMotion: reduceMotion)

            HStack(spacing: 14) {
                featureLabel(icon: "waveform", label: "Live transcription")
                featureLabel(icon: "sparkles", label: "AI answers")
                featureLabel(icon: "eye.slash", label: "Stealth mode")
            }
            .fixedSize(horizontal: true, vertical: false)
            .reveal(isVisible, index: 2, reduceMotion: reduceMotion)
        }
    }

    private func featureLabel(icon: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.brandOrange)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(subtitleColor)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    // MARK: - Background

    private var background: some View {
        ZStack {
            LinearGradient(colors: authBackgroundColors, startPoint: .top, endPoint: .bottom)

            // One warm source behind the mark that eases toward the pointer.
            // Decorative only, so it is a spring with no overshoot rather than
            // a value pinned to the cursor.
            RadialGradient(
                colors: [Color.brandOrange.opacity(colorScheme == .light ? 0.10 : 0.13), .clear],
                center: pointer,
                startRadius: 0,
                endRadius: 320
            )
            .animation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 1), value: pointer)
        }
        .ignoresSafeArea()
    }

    /// Pointer position as a fraction of the window, softened so the glow
    /// drifts toward the cursor instead of tracking it one-to-one.
    private func pointer(for point: CGPoint) -> UnitPoint {
        let x = min(max(point.x / max(windowSize.width, 1), 0), 1)
        let y = min(max(point.y / max(windowSize.height, 1), 0), 1)
        return UnitPoint(x: 0.5 + (x - 0.5) * 0.5, y: 0.16 + (y - 0.16) * 0.35)
    }

    // MARK: - Tokens

    /// `cubic-bezier(0.23, 1, 0.32, 1)` — strong ease-out, so each piece is
    /// already moving on the first frame.
    static func entrance(delay: TimeInterval) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: 0.5).delay(delay)
    }

    private var authBackgroundColors: [Color] {
        if colorScheme == .light {
            return [
                Color(red: 0.96, green: 0.96, blue: 0.97),
                Color(red: 0.92, green: 0.92, blue: 0.94)
            ]
        }

        // Warm near-black, matching the site's --surface-base (#07070a) and the
        // onboarding window. Was a blue-leaning near-black.
        return [
            Color(red: 0x0D / 255, green: 0x0D / 255, blue: 0x11 / 255),
            Color(red: 0x07 / 255, green: 0x07 / 255, blue: 0x0A / 255),
            Color.black
        ]
    }

    private var primaryTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.90) : Color.white.opacity(0.95)
    }

    private var subtitleColor: Color {
        colorScheme == .light ? Color.black.opacity(0.52) : Color.white.opacity(0.45)
    }

    private var footerTextColor: Color {
        colorScheme == .light ? Color.black.opacity(0.38) : Color.white.opacity(0.28)
    }
}

private extension NSSize {
    var cgSize: CGSize { CGSize(width: width, height: height) }
}

// MARK: - Entrance stagger

extension View {
    /// Rises a few points and un-blurs into place, offset by `index` so a group
    /// of siblings cascades. Short steps (55ms): a long stagger makes the form
    /// feel slow, and nothing here blocks input while it plays.
    func reveal(_ isVisible: Bool, index: Int, reduceMotion: Bool) -> some View {
        self
            .opacity(isVisible || reduceMotion ? 1 : 0)
            .offset(y: isVisible || reduceMotion ? 0 : 10)
            .blur(radius: isVisible || reduceMotion ? 0 : 4)
            .animation(
                reduceMotion ? nil : AuthGateView.entrance(delay: 0.06 + Double(index) * 0.055),
                value: isVisible
            )
    }
}

#Preview("Auth gate") {
    AuthGateView()
        .frame(width: 500, height: 700)
}
