import AppKit
import AVFoundation
import SwiftUI

// MARK: - Media

/// The product clip shown beside the Welcome screen. It is the same silent
/// recording of the real app that the website's hero plays, bundled so setup
/// works offline.
enum OnboardingMedia {
    static var videoURL: URL? { url("onboarding-hero", "mp4") }
    /// The Meeting Flow app icon, as macOS shows it in permission prompts and in Settings lists.
    static var appIcon: NSImage? { url("AppIcon", "png").flatMap { NSImage(contentsOf: $0) } }
    static var poster: NSImage? { url("onboarding-hero-poster", "jpg").flatMap { NSImage(contentsOf: $0) } }

    private static func url(_ name: String, _ ext: String) -> URL? {
        // SwiftPM flattens processed resources into the bundle root.
        let bundle = Bundle.safeModule
        if let found = bundle.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext) { return found }
        #if DEBUG
        // `swift run` and tests: the generated accessor knows the build directory.
        // It traps when the bundle is missing, so it is never reached in a shipped app.
        return Bundle.module.url(forResource: name, withExtension: ext)
        #else
        return nil
        #endif
    }
}

/// A muted, looping `AVPlayerLayer`. The poster stays visible until the first
/// frame is ready, so there is never a black flash.
@MainActor
final class HeroPlayerView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var readyTimer: Timer?
    var onReady: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func load(_ url: URL) {
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.actionAtItemEnd = .advance
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        playerLayer.player = queue
        player = queue
        readyTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.playerLayer.isReadyForDisplay else { return }
                self.readyTimer?.invalidate()
                self.readyTimer = nil
                self.onReady?()
            }
        }
    }

    /// True once the first frame can be drawn.
    var hasFirstFrame: Bool { playerLayer.isReadyForDisplay }
    /// True while the clip is actually advancing.
    var isAdvancing: Bool { (player?.rate ?? 0) > 0 }

    func setPlaying(_ playing: Bool) {
        if playing { player?.play() } else { player?.pause() }
    }

    func teardown() {
        readyTimer?.invalidate()
        player?.pause()
        looper?.disableLooping()
        playerLayer.player = nil
        player = nil
        looper = nil
    }
}

struct HeroVideoView: NSViewRepresentable {
    let url: URL
    let isPlaying: Bool
    let onReady: () -> Void

    func makeNSView(context: Context) -> HeroPlayerView {
        let view = HeroPlayerView()
        view.onReady = onReady
        view.load(url)
        view.setPlaying(isPlaying)
        return view
    }

    func updateNSView(_ view: HeroPlayerView, context: Context) {
        view.setPlaying(isPlaying)
    }

    static func dismantleNSView(_ view: HeroPlayerView, coordinator: ()) {
        view.teardown()
    }
}

/// The actual square app icon, as macOS shows it in System Settings lists and permission prompts.
struct AppTileView: View {
    let size: CGFloat
    var body: some View {
        Group {
            if let image = OnboardingMedia.appIcon { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else { RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(OB.accent) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The bare orange mark with no plate, tile or background (Welcome screen).
struct BrandMarkView: View {
    let size: CGFloat
    private static let image: NSImage? = {
        let bundle = Bundle.safeModule
        var url = bundle.url(forResource: "AppLogoMark", withExtension: "png") ?? Bundle.main.url(forResource: "AppLogoMark", withExtension: "png")
        #if DEBUG
        if url == nil { url = Bundle.module.url(forResource: "AppLogoMark", withExtension: "png") }
        #endif
        return url.flatMap { NSImage(contentsOf: $0) }
    }()

    var body: some View {
        Group {
            if let image = Self.image { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else { Image(systemName: "waveform.circle").resizable().scaledToFit().foregroundStyle(OB.accent) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The latest Meeting Flow mark, the frosted logo on its round orange plate (the one on the control bar),
/// at a total footprint of `size`. No square icon tile.
struct AppIconView: View {
    let size: CGFloat

    var body: some View {
        AppLogoMarkView(size: max(8, size - 12))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Stage container

/// The right-hand pane: a quiet field with a soft light at the top that holds
/// one illustration for the current step.
struct OnboardingStageBackground: View {
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }
    /// Grid pitch in points; quiet enough to read as texture, not as a chart.
    private let pitch: CGFloat = 44

    var body: some View {
        ZStack {
            OB.stage
            // Two soft pools of brand light, offset so the stage never looks centred on nothing.
            RadialGradient(colors: [Color.brandOrange.opacity(dark ? 0.16 : 0.14), .clear],
                           center: UnitPoint(x: 0.82, y: 0.08), startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color.brandOrange.opacity(dark ? 0.07 : 0.08), .clear],
                           center: UnitPoint(x: 0.1, y: 0.95), startRadius: 0, endRadius: 360)
            grid
                // The grid dissolves toward the edges, so it fades out instead of ending in a line.
                .mask(RadialGradient(colors: [.black, .black.opacity(0.0)], center: .center,
                                     startRadius: 40, endRadius: 520))
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var grid: some View {
        Canvas { context, size in
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += pitch }
            var y: CGFloat = 0
            while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += pitch }
            context.stroke(path, with: .color(dark ? Color.white.opacity(0.055) : Color.black.opacity(0.06)), lineWidth: 0.5)
        }
    }
}

// MARK: - Welcome: the product clip

struct WelcomeStage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @State private var videoReady = false

    private let poster = OnboardingMedia.poster
    private let videoURL = OnboardingMedia.videoURL

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Color.black
                if let poster {
                    Image(nsImage: poster).resizable().aspectRatio(contentMode: .fit)
                }
                // Reduced motion keeps the still, exactly as the website does.
                if !reduceMotion, let videoURL {
                    HeroVideoView(url: videoURL, isPlaying: activeState != .inactive) { videoReady = true }
                        .opacity(videoReady ? 1 : 0)
                        .animation(OB.ease(0.35), value: videoReady)
                }
            }
            .aspectRatio(8.0 / 5.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(OB.line2, lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 28, y: 14)
            .accessibilityElement()
            .accessibilityLabel("Meeting Flow demonstration: start a meeting, read live transcripts and private AI answers, then see the screen-share view.")

            Text("Start a meeting, get a live answer, check the screen-share view.")
                .font(.system(size: 12))
                .foregroundStyle(OB.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 32)
    }
}

// MARK: - Overlay preview (use case and ready)

/// A miniature of the real overlay answering a question. The question and the
/// answer arrive one after the other, and the answer streams word by word.
struct OverlayPreview: View {
    let sample: (question: String, answer: String)
    var animated = true
    var dimmed = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var listening = false
    @State private var showQuestion = false
    @State private var wordCount = 0

    private var words: [Substring] { sample.answer.split(separator: " ") }
    private var finished: Bool { wordCount >= words.count }
    private var shortcutLabel: String { ShortcutCatalog.label("toggle") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(listening ? OB.ok : OB.faint).frame(width: 6, height: 6)
                Text(listening ? "Listening" : "Ready")
                Spacer()
                Text(shortcutLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(OB.line2))
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(OB.muted)
            .padding(.horizontal, 16).padding(.vertical, 12)
            OBHairline()

            VStack(alignment: .leading, spacing: 14) {
                if showQuestion {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Heard").font(.system(size: 11, weight: .medium)).foregroundStyle(OB.faint)
                        Text(sample.question).font(.system(size: 12)).foregroundStyle(OB.muted)
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                }
                if wordCount > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Suggested answer").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.brandOrangeSoft)
                        Text(words.prefix(wordCount).joined(separator: " "))
                            .font(.system(size: 13))
                            .foregroundStyle(OB.fg)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 15)
                    // The rule is an overlay so it takes the text's height instead of stretching.
                    .overlay(alignment: .leading) { Rectangle().fill(OB.accent).frame(width: 2) }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        }
        .frame(maxWidth: 420)
        // The panel follows the palette: dark on Ember, light on Paper.
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(OB.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(OB.line2, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 24, y: 12)
        .opacity(dimmed ? 0.4 : 1)
        .task(id: sample.question) { await play() }
        .accessibilityElement(children: .combine)
    }

    private func play() async {
        if reduceMotion || !animated {
            listening = true; showQuestion = true; wordCount = words.count
            return
        }
        listening = false; showQuestion = false; wordCount = 0
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        listening = true
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        withAnimation(OB.ease(0.28)) { showQuestion = true }
        try? await Task.sleep(for: .milliseconds(700))
        for index in 1...max(1, words.count) {
            guard !Task.isCancelled else { return }
            withAnimation(index == 1 ? OB.ease(0.28) : nil) { wordCount = index }
            try? await Task.sleep(for: .milliseconds(46))
        }
    }
}

// MARK: - Use case

struct UseCaseStage: View {
    let useCase: OnboardingUseCase?
    let role: String
    let experience: String
    let answerLanguage: String
    let audioLanguage: String

    var body: some View {
        VStack(spacing: 22) {
            OverlayPreview(sample: useCase?.sample ?? OnboardingUseCase.defaultSample, animated: useCase != nil, dimmed: useCase == nil)
                .id(useCase?.rawValue ?? "none")
            if useCase == nil {
                Text("Choose one to preview")
                    .font(.system(size: 11.5)).foregroundStyle(OB.faint)
            } else {
                FlowLayout(spacing: 6, alignment: .center) {
                    chip(useCase?.title ?? "", emphasized: true)
                    if !role.isEmpty { chip(role + (experience.isEmpty ? "" : " · \(experience)")) }
                    chip("Answers in \(answerLanguage)")
                    chip("Hearing \(audioLanguage)")
                }
                .frame(maxWidth: 420)
            }
        }
        .padding(.horizontal, 32)
    }

    private func chip(_ text: String, emphasized: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(emphasized ? OB.fg : OB.muted)
            .padding(.horizontal, 11).padding(.vertical, 4)
            .overlay(Capsule().strokeBorder(emphasized ? OB.line2 : OB.line, lineWidth: 1))
    }
}

// MARK: - Access: what macOS is about to ask, and where to click

/// A picture of the macOS prompt or the Settings switch the person needs to use
/// next, with a pointer that shows where to click. The real prompt appears over
/// the app; this shows them the way before it does.
struct AccessStage: View {
    let pending: OnboardingPermissions.Permission?
    let screenAwaitingSettings: Bool
    var systemAudioAwaitingSettings = false

    var body: some View {
        ZStack {
            switch pending {
            case .microphone:
                VStack(spacing: 18) {
                    MacPromptMock(title: "“Meeting Flow” would like to access the Microphone.",
                                  message: "Meeting Flow uses your microphone to hear your side of the call.",
                                  symbol: "mic.fill")
                    GuideSteps(title: "What to do", note: nil,
                               steps: ["Click Allow microphone.", "Click Allow in the macOS prompt."], current: 0)
                }
                .transition(.obPane)
            case .screenRecording:
                VStack(spacing: 16) {
                    if screenAwaitingSettings { SettingsMock() } else { ScreenPromptMock() }
                    GuideSteps(title: "What to do",
                               note: "macOS calls this Screen & System Audio Recording.",
                               steps: ["Click Allow screen & audio.",
                                       "Click Open System Settings.",
                                       "Turn on Meeting Flow.",
                                       "If asked, choose Quit & Reopen. Setup resumes here."],
                               current: screenAwaitingSettings ? 2 : 0)
                }
                .transition(.obPane)
            case .systemAudio:
                VStack(spacing: 16) {
                    if systemAudioAwaitingSettings {
                        SettingsMock(title: "System Audio Recording Only",
                                     subtitle: "Allow the applications below to access and record your system audio.")
                    } else {
                        MacPromptMock(title: "“Meeting Flow” would like to record system audio.",
                                      message: "Meeting Flow uses it to hear the other people on your call.",
                                      symbol: "speaker.wave.2.fill")
                    }
                    GuideSteps(title: "What to do",
                               note: "Screen Recording is on. macOS also asks for System Audio Recording.",
                               steps: systemAudioAwaitingSettings
                                   ? ["Click Open System Settings.", "Under System Audio Recording Only, turn on Meeting Flow."]
                                   : ["Click Allow system audio.", "Click Allow in the macOS prompt."],
                               current: 0)
                }
                .transition(.obPane)
            case nil:
                VStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        AppTileView(size: 72)
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(OB.bg)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(OB.fg))
                            .overlay(Circle().strokeBorder(OB.bg, lineWidth: 3))
                            .offset(x: 8, y: 6)
                    }
                    Text("Both permissions are on").font(.system(size: 15, weight: .semibold)).foregroundStyle(OB.fg)
                }
                .transition(.obPane)
            }
        }
        .animation(OB.ease(0.28), value: pending)
        .padding(.horizontal, 32)
    }
}

private extension AnyTransition {
    static var obPane: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: OBShift(scale: 0.985, blur: 3, opacity: 0), identity: OBShift()),
            removal: .modifier(active: OBShift(blur: 2, opacity: 0), identity: OBShift())
        )
    }
}

/// A pointer that glides in from the lower right and settles on its target.
private struct PointerHint: View {
    @State private var arrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(OB.accent)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
            .offset(x: arrived || reduceMotion ? 0 : 90, y: arrived || reduceMotion ? 0 : 70)
            .opacity(arrived || reduceMotion ? 1 : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(OB.ease(1.1).delay(0.5)) { arrived = true }
            }
            .accessibilityHidden(true)
    }
}

private struct MacPromptMock: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                AppTileView(size: 56)
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color(red: 0.04, green: 0.52, blue: 1)))
                    .overlay(Circle().strokeBorder(Color(white: 0.95), lineWidth: 2))
                    .offset(x: 6, y: 4)
            }
            Text(title).font(.system(size: 13, weight: .bold)).multilineTextAlignment(.center)
            Text(message).font(.system(size: 11.5)).foregroundStyle(Color.black.opacity(0.6)).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                mockButton("Don't Allow", primary: false)
                mockButton("Allow", primary: true)
                    .overlay(alignment: .bottomTrailing) { PointerHint().offset(x: 10, y: 16) }
            }
            .padding(.top, 4)
        }
        .foregroundStyle(Color(white: 0.1))
        .padding(20)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.95)))
        .shadow(color: .black.opacity(0.4), radius: 28, y: 16)
        .accessibilityHidden(true)
    }

    private func mockButton(_ text: String, primary: Bool) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(primary ? Color.white : Color(white: 0.1))
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(primary ? Color(red: 0.04, green: 0.52, blue: 1) : Color.white))
            .shadow(color: .black.opacity(0.15), radius: 0.5, y: 0.5)
    }
}

/// The prompt macOS shows the first time Meeting Flow asks to hear system audio.
private struct ScreenPromptMock: View {
    var body: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                AppTileView(size: 56)
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 20)).foregroundStyle(Color(red: 0.95, green: 0.26, blue: 0.26))
                    .background(Circle().fill(.white).padding(2))
                    .offset(x: 4, y: 2)
            }
            Text("“Meeting Flow” would like to record this computer’s screen and audio.")
                .font(.system(size: 13, weight: .bold)).multilineTextAlignment(.center)
            Text("Grant access to this application in Privacy & Security settings, located in System Settings.")
                .font(.system(size: 11.5)).foregroundStyle(Color.black.opacity(0.6)).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                promptButton("Open System Settings", primary: false)
                    .overlay(alignment: .bottomTrailing) { PointerHint().offset(x: 10, y: 16) }
                promptButton("Deny", primary: true)
            }
            .padding(.top, 4)
        }
        .foregroundStyle(Color(white: 0.1))
        .padding(20)
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.95)))
        .shadow(color: .black.opacity(0.4), radius: 28, y: 16)
        .accessibilityHidden(true)
    }

    private func promptButton(_ text: String, primary: Bool) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(primary ? Color.white : Color(white: 0.1))
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(primary ? Color(red: 0.04, green: 0.52, blue: 1) : Color.white))
            .shadow(color: .black.opacity(0.15), radius: 0.5, y: 0.5)
    }
}

private struct SettingsMock: View {
    var title = "Screen & System Audio Recording"
    var subtitle = "Allow the applications below to record your screen and audio."

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 11)).foregroundStyle(Color.black.opacity(0.5))
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
            VStack(spacing: 0) {
                row("Zoom", on: true, blurred: true)
                row("Teams", on: true, blurred: true)
                row("Meeting Flow", on: false, blurred: false, highlight: true)
                row("Google Chrome", on: false, blurred: true)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .foregroundStyle(Color(white: 0.1))
        .frame(width: 420)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.95)))
        .shadow(color: .black.opacity(0.4), radius: 28, y: 16)
        .accessibilityHidden(true)
    }

    private func row(_ name: String, on: Bool, blurred: Bool, highlight: Bool = false) -> some View {
        HStack(spacing: 10) {
            if highlight {
                AppTileView(size: 26)
            } else {
                RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.85)).frame(width: 22, height: 22)
            }
            Text(name).font(.system(size: 12.5, weight: .medium)).blur(radius: blurred ? 3 : 0).opacity(blurred ? 0.6 : 1)
            Spacer()
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? Color(red: 0.04, green: 0.52, blue: 1) : Color(white: 0.83))
                Circle().fill(.white).frame(width: 16, height: 16).padding(2)
            }
            .frame(width: 34, height: 20)
            .overlay(alignment: .bottomTrailing) { if highlight { PointerHint().offset(x: 8, y: 14) } }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Color(white: 0.92)).frame(height: 1) }
    }
}

/// A short numbered "what to do", so the person always knows the next click.
private struct GuideSteps: View {
    let title: String
    let note: String?
    let steps: [String]
    let current: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(OB.muted)
            if let note {
                Text(note).font(.system(size: 11.5)).foregroundStyle(OB.faint).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(index == current ? Color.white : OB.muted)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(index == current ? OB.accent : Color.clear))
                        .overlay(Circle().strokeBorder(index == current ? Color.clear : OB.line2, lineWidth: 1))
                    Text(text).font(.system(size: 12)).foregroundStyle(index == current ? OB.fg : OB.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .frame(width: 400, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(OB.line, lineWidth: 1))
        .animation(OB.ease(0.2), value: current)
    }
}

// MARK: - Account: the profile that saves

struct AccountStage: View {
    let useCase: OnboardingUseCase?
    let role: String
    let experience: String
    let answerLanguage: String
    let audioLanguage: String
    let micGranted: Bool
    let screenGranted: Bool
    let signedIn: Bool

    var body: some View {
        if signedIn {
            SignedInConfirmation()
        } else {
            RefinedOverlayStage()
        }
    }

    private func row(_ title: String, _ value: String, dot: Bool? = nil, last: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(OB.muted).frame(width: 104, alignment: .leading)
            Text(value).fontWeight(.medium).foregroundStyle(OB.fg).lineLimit(1)
            Spacer()
            if let dot { Circle().fill(dot ? OB.ok : OB.faint).frame(width: 8, height: 8) }
        }
        .font(.system(size: 12.5))
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { if !last { OBHairline() } }
    }
}

// MARK: - Ready

struct ReadyStage: View {
    let useCase: OnboardingUseCase?
    let overlayVisible: Bool
    let shortcutDown: Bool

    var body: some View {
        VStack(spacing: 18) {
            ZStack(alignment: .top) {
                DesktopBackdrop()
                GeometryReader { proxy in
                    let scale = min(1, (proxy.size.width - 28) / ControlBarPreview.idealWidth)
                    VStack(spacing: 14) {
                        ControlBarPreview(transcriptVisible: overlayVisible, shortcutDown: shortcutDown,
                                          profileName: useCase?.title.components(separatedBy: " ").first ?? "General")
                            .scaleEffect(scale, anchor: .top)
                            .frame(width: ControlBarPreview.idealWidth * scale, height: 52 * scale)
                        ZStack {
                            OverlayPreview(sample: useCase?.sample ?? OnboardingUseCase.defaultSample)
                                .scaleEffect(min(1, (proxy.size.width - 28) / 420), anchor: .top)
                                .opacity(overlayVisible ? 1 : 0)
                            Text("Transcript closed")
                                .font(.system(size: 12)).foregroundStyle(OB.faint)
                                .frame(maxWidth: .infinity, minHeight: 120)
                                .background(RoundedRectangle(cornerRadius: 14).fill(OB.stage.opacity(0.85)))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(OB.line2, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                                .padding(.horizontal, 14)
                                .opacity(overlayVisible ? 0 : 1)
                        }
                        // Shortcuts are used constantly, so the toggle never animates.
                        .transaction { $0.animation = nil }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
                }
            }
            .frame(maxWidth: 520, maxHeight: 440)
            HStack(spacing: 6) {
                Text("Hold")
                keycap("⌥"); keycap("⌘")
                Text("to see all shortcuts")
            }
            .font(.system(size: 12)).foregroundStyle(OB.faint)
        }
        .padding(.horizontal, 28)
    }

    private func keycap(_ text: String) -> some View {
        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(OB.muted)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(OB.line2, lineWidth: 1))
    }
}

// MARK: - Sign in: the refined overlay in a call

/// The answer-first overlay over a video call, drawn natively so it matches the
/// shipped layout: bar on top, a listening line, the heard question, the answer
/// streaming under it, quick refinements, then a one-line composer. It loops.
struct RefinedOverlayStage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var seconds = 0
    @State private var showMoment = false
    @State private var wordCount = 0
    @State private var showChips = false
    @State private var pulse = false

    private let question = "What's blocking the launch?"
    private let answer = "The launch is waiting on QA sign-off. Keep the release date and review any open issues on Thursday."
    private var words: [Substring] { answer.split(separator: " ") }

    var body: some View {
        VStack(spacing: 18) {
            ZStack(alignment: .top) {
                DesktopBackdrop()
                GeometryReader { proxy in
                    let scale = min(1, (proxy.size.width - 28) / 460)
                    VStack(spacing: 10) {
                        // The bar floats on its own, apart from the answer panel.
                        bar
                            .background(Capsule().fill(OB.card))
                            .overlay(Capsule().strokeBorder(OB.line2, lineWidth: 1))
                            .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
                        panel
                    }
                    .frame(width: 460)
                    .scaleEffect(scale, anchor: .top)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
                }
            }
            .frame(maxWidth: 520, maxHeight: 440)
            Text("Answers appear here, private to you, while you stay in the call.")
                .font(.system(size: 12)).foregroundStyle(OB.muted).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
        .task { await play() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: the Meeting Flow overlay over a video call, listening, then showing a suggested answer.")
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 6) {
                                Image(systemName: "ear").font(.system(size: 10, weight: .semibold)).foregroundStyle(OB.ok)
                                Text("Listening to meeting")
                            }
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(OB.muted)

                            if showMoment {
                                HStack(spacing: 8) {
                                    Label("Transcript", systemImage: "text.bubble")
                                        .font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(Capsule().fill(OB.rowHi))
                                    Circle().fill(OB.ok).frame(width: 6, height: 6)
                                    Text(question).italic().font(.system(size: 12)).foregroundStyle(OB.muted)
                                }
                                .foregroundStyle(OB.fg)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                            }
                            Text(words.prefix(wordCount).joined(separator: " "))
                                .font(.system(size: 13.5)).foregroundStyle(OB.fg).lineSpacing(3)
                                .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                            HStack(spacing: 8) {
                                ForEach(["Clarify", "Shorter", "Add example"], id: \.self) { title in
                                    Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(OB.muted)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .overlay(Capsule().strokeBorder(OB.line2, lineWidth: 1))
                                }
                            }
                            .opacity(showChips ? 1 : 0).offset(y: showChips ? 0 : 5)
                            HStack {
                                Text("Ask anything, or tell AI what to change").font(.system(size: 11.5)).foregroundStyle(OB.faint)
                                Spacer()
                                Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).foregroundStyle(OB.bg)
                                    .frame(width: 22, height: 22).background(Circle().fill(OB.fg.opacity(0.85)))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Capsule().fill(OB.row))
                            .overlay(Capsule().strokeBorder(OB.line2, lineWidth: 1))
                        }
        .padding(14)
        .frame(width: 460)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(OB.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(OB.line2, lineWidth: 1))
        .shadow(color: .black.opacity(0.2), radius: 22, y: 10)
    }

    private var bar: some View {
        HStack(spacing: 8) {
            AppIconView(size: 24)
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 6, height: 6).opacity(pulse ? 1 : 0.35)
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
                Image(systemName: "pause.fill").font(.system(size: 9))
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(OB.fg)
            .padding(.horizontal, 9).padding(.vertical, 5).background(Capsule().fill(OB.rowHi))
            ForEach(["Answer", "Screen", "Hide"], id: \.self) { title in
                Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(OB.muted)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .overlay(Capsule().strokeBorder(OB.line2, lineWidth: 1))
            }
            Spacer(minLength: 0)
            Circle().fill(Color.red).frame(width: 22, height: 22)
                .overlay(RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 7, height: 7))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private func play() async {
        if reduceMotion {
            seconds = 768; showMoment = true; wordCount = words.count; showChips = true; pulse = true
            return
        }
        while !Task.isCancelled {
            seconds = 768; showMoment = false; wordCount = 0; showChips = false
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(OB.ease(0.28)) { showMoment = true }
            seconds += 1
            try? await Task.sleep(for: .milliseconds(700))
            for index in 1...words.count {
                guard !Task.isCancelled else { return }
                wordCount = index
                if index % 4 == 0 { seconds += 1 }
                try? await Task.sleep(for: .milliseconds(55))
            }
            withAnimation(OB.ease(0.3)) { showChips = true }
            try? await Task.sleep(for: .milliseconds(4500))
        }
    }
}

// MARK: - Signed in

/// A plain confirmation after signing in: a check that pops in over a soft ring,
/// then the line under it. No setup summary, which only restated defaults.
struct SignedInConfirmation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().stroke(OB.ok.opacity(0.35), lineWidth: 2)
                    .frame(width: 132, height: 132)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                    .opacity(shown || reduceMotion ? 1 : 0)
                Circle().fill(OB.ok).frame(width: 96, height: 96)
                    .shadow(color: OB.ok.opacity(0.35), radius: 24, y: 8)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.4)
                Image(systemName: "checkmark")
                    .font(.system(size: 42, weight: .bold)).foregroundStyle(.white)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.2)
                    .opacity(shown || reduceMotion ? 1 : 0)
            }
            Text("You're signed in")
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(OB.fg)
                .opacity(shown || reduceMotion ? 1 : 0)
                .offset(y: shown || reduceMotion ? 0 : 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.68)) { shown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You're signed in")
    }
}
