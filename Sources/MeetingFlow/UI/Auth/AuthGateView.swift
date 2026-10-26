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

    /// How long the signed-in confirmation stays up before the window closes.
    /// Long enough to read one line, short enough that it never feels like a
    /// wait: the app is already usable behind it.
    static let confirmationDuration: TimeInterval = 1.7

    @ObservedObject private var auth = SupabaseService.shared
    @AppStorage("isStealthMode") private var isStealthMode = true
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isVisible = false
    @State private var isSignUp = false
    @State private var pointer: UnitPoint = .init(x: 0.5, y: 0.16)
    @State private var windowSize: CGSize = Self.minimumContentSize.cgSize

    var body: some View {
        ZStack {
            background

            form
                .opacity(auth.isAuthenticated ? 0 : 1)
                .scaleEffect(auth.isAuthenticated && !reduceMotion ? 0.98 : 1)
                .blur(radius: auth.isAuthenticated && !reduceMotion ? 4 : 0)
                .allowsHitTesting(!auth.isAuthenticated)
                .accessibilityHidden(auth.isAuthenticated)
                // Exit is quicker than the arrival that follows it.
                .animation(reduceMotion ? .easeOut(duration: 0.12) : OverlayMotion.surface(0.2), value: auth.isAuthenticated)

            if auth.isAuthenticated {
                SignedInConfirmation(
                    user: auth.currentUser,
                    footnote: .init(
                        icon: isStealthMode ? "eye.slash" : "menubar.rectangle",
                        text: isStealthMode
                            ? "Stealth mode is on — hidden from screen sharing"
                            : "Meeting Flow is running in your menu bar"
                    ),
                    primary: primaryTextColor,
                    secondary: subtitleColor,
                    reduceMotion: reduceMotion
                )
                .padding(.horizontal, 24)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        .onContinuousHover { phase in
            guard !reduceMotion, case .active(let point) = phase else { return }
            pointer = pointer(for: point)
        }
        .onAppear { isVisible = true }
    }

    // MARK: - Form

    private var form: some View {
        ZStack {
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

// MARK: - Signed-in confirmation

/// Shown in place of the form the moment a session exists. Signing in used to
/// close the window with nothing in its place — with stealth on the app also
/// leaves the Dock, so there was no sign at all that it had worked.
///
/// Seen once per sign-in, so it can spend a little motion: the ring draws, the
/// check follows it, then the text rises in a short stagger. Everything is on
/// the strong ease-out so each piece is moving on its first frame.
struct SignedInConfirmation: View {
    struct Footnote {
        let icon: String
        let text: String
    }

    let user: SupabaseUser?
    let footnote: Footnote?
    let primary: Color
    let secondary: Color
    let reduceMotion: Bool

    @State private var ringProgress: CGFloat = 0
    @State private var checkProgress: CGFloat = 0
    @State private var markVisible = false
    @State private var textVisible = false

    private var identity: String? {
        if let name = user?.fullName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return user?.email
    }

    var body: some View {
        VStack(spacing: 0) {
            mark
                .padding(.bottom, 22)

            Text("You're signed in")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(primary)
                .reveal(textVisible, index: 0, reduceMotion: reduceMotion)

            if let identity {
                Text(identity)
                    .font(.system(size: 13))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 5)
                    .reveal(textVisible, index: 1, reduceMotion: reduceMotion)
            }

            if let footnote {
                HStack(spacing: 6) {
                    Image(systemName: footnote.icon)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.brandOrange)
                    Text(footnote.text)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(secondary)
                }
                .padding(.top, 18)
                .reveal(textVisible, index: 3, reduceMotion: reduceMotion)
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .onAppear(perform: play)
    }

    private var mark: some View {
        ZStack {
            Circle()
                .fill(Color.statusSuccess.opacity(0.12))
            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(Color.statusSuccess, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            CheckShape()
                .trim(from: 0, to: checkProgress)
                .stroke(Color.statusSuccess, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                .padding(20)
        }
        .frame(width: 68, height: 68)
        // Never from nothing: the disc starts at 0.92 and blurred.
        .scaleEffect(markVisible || reduceMotion ? 1 : 0.92)
        .blur(radius: markVisible || reduceMotion ? 0 : 4)
        .opacity(markVisible || reduceMotion ? 1 : 0)
    }

    private func play() {
        guard !reduceMotion else {
            markVisible = true; ringProgress = 1; checkProgress = 1; textVisible = true
            return
        }
        // The form is leaving for the first 0.2s; arrive as it clears.
        withAnimation(AuthGateView.entrance(delay: 0.1)) { markVisible = true }
        withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.5).delay(0.14)) { ringProgress = 1 }
        withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.32).delay(0.42)) { checkProgress = 1 }
        // `reveal` carries its own stagger, so the hold is a plain wait.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            textVisible = true
        }
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.04, y: rect.minY + rect.height * 0.54))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.86))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.96, y: rect.minY + rect.height * 0.16))
        return path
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
