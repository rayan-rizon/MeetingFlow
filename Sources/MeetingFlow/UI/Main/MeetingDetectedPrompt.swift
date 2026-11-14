import AppKit
import MeetingFlowCore
import SwiftUI

// MARK: - Prompt

/// The "Zoom call · Start Meeting Flow?" card, top-right.
///
/// A non-activating panel: it never takes focus from the call, and with
/// stealth on it is excluded from screen sharing like every other Meeting Flow
/// window, so the other side of a shared screen never sees it.
///
/// Motion follows the overlay: it drops in from the top edge on a critically
/// damped spring (no overshoot — nothing was thrown) and leaves the same way,
/// faster. The panel stays put; only the card inside it moves, so the
/// animation can be reversed mid-flight if a new call replaces it.
@MainActor
enum MeetingDetectedPrompt {
    private static var panel: NSPanel?
    private static var presentation: MeetingPromptPresentation?
    private static var stealthObserver: NSObjectProtocol?
    static var isShowing: Bool { panel != nil || CallDetectionCenter.shared.current != nil }

    /// Where the prompt goes: under the control bar when the overlay is on
    /// screen (it then shares the overlay's stealth protection and position),
    /// otherwise a floating card top-right.
    static func show(meeting: DetectedMeeting, onStart: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        dismiss()
        if UnifiedWindowController.shared.runtimeSnapshot?.isVisible == true {
            CallDetectionCenter.shared.present(meeting, onStart: onStart, onDismiss: onDismiss)
        } else {
            showFloating(meeting: meeting, onStart: onStart, onDismiss: onDismiss)
        }
    }

    /// Card plus room for its shadow; the panel itself draws nothing.
    private static let shadowInset: CGFloat = 18
    static let cardSize = CGSize(width: 420, height: 74)

    private static func showFloating(meeting: DetectedMeeting, onStart: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        if let panel { panel.orderOut(nil) }
        let size = NSSize(width: cardSize.width + shadowInset * 2, height: cardSize.height + shadowInset * 2)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.sharingType = UserDefaults.standard.bool(forKey: "isStealthMode") ? .none : .readOnly
        // Turning stealth on while the card is up hides it from capture at once.
        stealthObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak panel] _ in
            MainActor.assumeIsolated {
                panel?.sharingType = UserDefaults.standard.bool(forKey: "isStealthMode") ? .none : .readOnly
            }
        }

        let model = MeetingPromptPresentation()
        let visible = TimeInterval(defaultMeetingPromptTiming().visibleMs) / 1000
        panel.contentView = NSHostingView(rootView: FloatingCallBanner(
            meeting: meeting, visibleSeconds: visible, model: model, onStart: onStart, onDismiss: onDismiss
        )
        .padding(shadowInset))
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            // The card's top edge sits 10pt under the menu bar, its right edge
            // 14pt in — where macOS puts its own notifications.
            panel.setFrameOrigin(NSPoint(x: frame.maxX - size.width - 14 + shadowInset,
                                         y: frame.maxY - size.height - 10 + shadowInset))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        self.presentation = model
    }

    static func dismiss() {
        CallDetectionCenter.shared.clear()
        if let stealthObserver { NotificationCenter.default.removeObserver(stealthObserver) }
        stealthObserver = nil
        guard let panel, let presentation else { return }
        self.panel = nil
        self.presentation = nil
        presentation.isShown = false
        // Matches the exit animation below, then removes the window.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(MeetingPromptPresentation.exitDuration + 0.02))
            panel.orderOut(nil)
        }
    }
}

@MainActor
final class MeetingPromptPresentation: ObservableObject {
    static let exitDuration: TimeInterval = OverlayMotion.quick
    @Published var isShown = false
}

/// The floating fallback: the same banner as under the control bar, with the
/// drop-in entrance (the overlay animates its own banners).
private struct FloatingCallBanner: View {
    let meeting: DetectedMeeting
    let visibleSeconds: TimeInterval
    @ObservedObject var model: MeetingPromptPresentation
    let onStart: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CallDetectedBanner(meeting: meeting, visibleSeconds: visibleSeconds, onStart: onStart, onDismiss: onDismiss)
            .frame(width: MeetingDetectedPrompt.cardSize.width)
            .modifier(PromptEntrance(isShown: model.isShown, reduceMotion: reduceMotion))
            .animation(model.isShown
                       ? (reduceMotion ? .easeOut(duration: OverlayMotion.fast) : .spring(response: 0.38, dampingFraction: 1))
                       : OverlayMotion.surface(MeetingPromptPresentation.exitDuration),
                       value: model.isShown)
            .onAppear { Task { @MainActor in model.isShown = true } }
    }
}

/// Drops in from the top edge, materializing (scale + blur) rather than just
/// fading; leaves along the same path. Reduce Motion keeps only the fade.
private struct PromptEntrance: ViewModifier {
    let isShown: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .scaleEffect(isShown || reduceMotion ? 1 : 0.96, anchor: .top)
            .offset(y: isShown || reduceMotion ? 0 : -10)
            .blur(radius: isShown || reduceMotion ? 0 : 4)
    }
}

/// "The call is live": a green dot with a soft ring. A 1.6s cycle — quick
/// enough not to read as a slow, nauseating oscillation.
private struct LiveDot: View {
    let animated: Bool
    var rim: Color = Color(white: 0.10)
    @State private var pulse = false

    var body: some View {
        ZStack {
            if animated {
                Circle()
                    .fill(Color.statusSuccess.opacity(0.5))
                    .scaleEffect(pulse ? 2.2 : 1)
                    .opacity(pulse ? 0 : 0.8)
            }
            Circle().fill(Color.statusSuccess)
            Circle().strokeBorder(rim, lineWidth: 1.5)
        }
        .frame(width: 10, height: 10)
        .onAppear {
            guard animated else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

private struct PromptPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(OverlayMotion.press, value: configuration.isPressed)
    }
}

// MARK: - In-overlay banner

/// The call the overlay is offering to start, shown under the control bar.
@MainActor
final class CallDetectionCenter: ObservableObject {
    static let shared = CallDetectionCenter()

    @Published private(set) var current: DetectedMeeting?
    private var onStart: (() -> Void)?
    private var onDismiss: (() -> Void)?

    func present(_ meeting: DetectedMeeting, onStart: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.onStart = onStart
        self.onDismiss = onDismiss
        current = meeting
    }

    func start() { onStart?() }
    func notNow() { onDismiss?() }

    func clear() {
        current = nil
        onStart = nil
        onDismiss = nil
    }
}

/// "Zoom call detected" under the control bar.
///
/// The one glass element in the overlay: a translucent pane that lets the dark
/// overlay show through, with a lit edge, an orange glass Start and a glass
/// close. The rest of the overlay stays flat (see MeetingFlowOverlayGlass), so
/// the banner reads as something floating on top of it, not part of the page.
struct CallDetectedBanner: View {
    let meeting: DetectedMeeting
    let visibleSeconds: TimeInterval
    let onStart: () -> Void
    let onDismiss: () -> Void
    var isStandaloneCard: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var remaining: CGFloat = 1

    private static let radius: CGFloat = 14
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.radius, style: .continuous) }

    private var glyph: String {
        switch meeting.platform {
        case .microsoftTeams: "person.2.fill"
        case .slack: "headphones"
        default: "video.fill"
        }
    }

    private var detail: String {
        meeting.surface == .browser
            ? "In your browser. Start Meeting Flow to follow along."
            : "Start Meeting Flow to follow along."
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                MeetingAppIcon(meeting: meeting)
                    .frame(width: 26, height: 26)
                LiveDot(animated: !reduceMotion, rim: Color(white: 0.16))
                    .scaleEffect(0.8)
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text("\(meeting.displayName) detected")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            startButton
            closeButton
        }
        .padding(.leading, isStandaloneCard ? 14 : 10)
        .padding(.trailing, isStandaloneCard ? 12 : 6)
        .padding(.vertical, isStandaloneCard ? 0 : 6)
        .frame(maxWidth: .infinity, maxHeight: isStandaloneCard ? .infinity : nil)
        .overlay(alignment: .bottom) { countdown }
        .modifier(BannerGlass(enabled: !isStandaloneCard, shape: shape, reduceTransparency: reduceTransparency))
        .padding(.horizontal, isStandaloneCard ? 0 : 8)
        .padding(.top, isStandaloneCard ? 0 : 8)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(meeting.displayName) call detected. Start Meeting Flow?")
        .onAppear { withAnimation(.linear(duration: visibleSeconds)) { remaining = 0 } }
    }

    /// The app's own pill (the "Start Meeting" button's style), so starting
    /// from the banner looks and feels like starting from the bar.
    private var startButton: some View {
        Button(action: onStart) {
            Label {
                Text("Start")
            } icon: {
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
        }
        .buttonStyle(.pillProminent)
        .shadow(color: Color.brandOrange.opacity(0.35), radius: 6, y: 2)
        .accessibilityLabel("Start Meeting Flow for this \(meeting.displayName) call")
    }

    private var closeButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(PromptPressStyle())
        .meetingFlowCircleGlass()
        .help("Not now")
        .accessibilityLabel("Not now")
    }

    private var countdown: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Color.brandOrange.opacity(0.7))
                .frame(width: proxy.size.width * remaining, height: 2)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The call app's own icon, read from the installed app (Zoom's blue camera,
/// Teams' purple tile) so the banner shows the real brand without shipping
/// anyone's artwork. Google Meet has no app; its official icon is fetched once
/// from Google's own CDN and cached. Offline, Meet gets a plain green tile.
struct MeetingAppIcon: View {
    let meeting: DetectedMeeting
    @StateObject private var remote = RemoteCallIcon()

    static let bundleIDs: [MeetingPlatform: [String]] = [
        .zoom: ["us.zoom.xos"],
        .microsoftTeams: ["com.microsoft.teams2", "com.microsoft.teams"],
        .webex: ["Cisco-Systems.Spark", "com.webex.meetingmanager"],
        .slack: ["com.tinyspeck.slackmacgap"],
    ]

    static func appIcon(for platform: MeetingPlatform) -> NSImage? {
        for id in bundleIDs[platform] ?? [] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return nil
    }

    var body: some View {
        // A Zoom or Teams call in a browser still shows the app's icon when
        // the app is installed: it is the same brand.
        if let icon = Self.appIcon(for: meeting.platform) ?? remote.image {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(red: 0.0, green: 0.54, blue: 0.48).gradient)
                .overlay {
                    Image(systemName: "video.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
                .task { await remote.load(meeting.platform) }
        }
    }
}

/// Official product icons for call services that have no desktop app, from
/// the vendor's own CDN. Cached on disk so a call shows its logo offline
/// after the first time.
@MainActor
final class RemoteCallIcon: ObservableObject {
    @Published private(set) var image: NSImage?

    static let sources: [MeetingPlatform: URL] = [
        .googleMeet: URL(string: "https://fonts.gstatic.com/s/i/productlogos/meet_2020q4/v1/web-96dp/logo_meet_2020q4_color_2x_web_96dp.png")!,
    ]

    private static func cacheURL(_ platform: MeetingPlatform) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CallIcons", isDirectory: true)
            .appendingPathComponent("\(platform).png")
    }

    func load(_ platform: MeetingPlatform) async {
        guard image == nil, let source = Self.sources[platform], let cache = Self.cacheURL(platform) else { return }
        if let data = try? Data(contentsOf: cache), let cached = NSImage(data: data) {
            image = cached
            return
        }
        var request = URLRequest(url: source, timeoutInterval: 8)
        request.cachePolicy = .returnCacheDataElseLoad
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < 512_000, let fetched = NSImage(data: data) else { return }
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cache)
        image = fetched
    }
}

/// Native Liquid Glass on macOS 26+, a thin material elsewhere, and a near-solid
/// pane when Reduce Transparency is on. Always a lit top edge.
private struct BannerGlass: ViewModifier {
    var enabled: Bool = true
    let shape: RoundedRectangle
    let reduceTransparency: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            Group {
                if reduceTransparency {
                    content.background(shape.fill(Color(white: 0.17)))
                } else if #available(macOS 26.0, *) {
                    content.glassEffect(.regular.tint(.white.opacity(0.06)).interactive(), in: shape)
                } else {
                    content.background {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(.white.opacity(0.07))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75
                )
            }
            .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        } else {
            content
        }
    }
}
