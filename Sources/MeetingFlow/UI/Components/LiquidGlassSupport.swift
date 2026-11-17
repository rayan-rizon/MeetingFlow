import SwiftUI

/// Uses the current macOS Liquid Glass API when it is available while retaining
/// an adaptive material surface on the app's macOS 14 deployment target.
struct MeetingFlowCapsuleGlass: ViewModifier {
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                isInteractive ? .regular.interactive() : .regular,
                in: Capsule()
            )
        } else {
            content
                .background {
                    Capsule().fill(Color(nsColor: .windowBackgroundColor).opacity(0.42))
                    Capsule().fill(.ultraThinMaterial)
                }
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

/// Circular controls use the same native/fallback treatment as capsule actions.
/// Keeping this separate preserves the actual hit shape and avoids stretching a
/// circular control into an arbitrary rounded rectangle.
struct MeetingFlowCircleGlass: ViewModifier {
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                isInteractive ? .regular.interactive() : .regular,
                in: Circle()
            )
        } else {
            content
                .background {
                    Circle().fill(Color(nsColor: .windowBackgroundColor).opacity(0.42))
                    Circle().fill(.ultraThinMaterial)
                }
                .overlay {
                    Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

/// How much of the desktop shows through the live panel.
///
/// The "Window Opacity" setting weighs the material, never the text: the words
/// on top are always fully opaque, so the glass can stay light. Legibility
/// comes from that and from the answer and transcript cards' own backing — a
/// heavy tint across the whole panel (tried at ~55%) just read as a dark slab.
/// The default (95%) sits at the panel's original tint; 100% is a little
/// firmer, and 50% is nearly clear glass.
enum OverlaySurface {
    /// See-through by default: the meeting stays visible behind the panel,
    /// while answers and the transcript keep their own solid reading surfaces.
    static let defaultOpacity = 0.35
    static let opacityRange: ClosedRange<Double> = 0.2...1.0
    /// The answer and transcript text size. 14 pt is macOS's standard reading
    /// size; 13 read as small at arm's length during a call.
    static let defaultFontSize: Double = 14
    static let fontSizeRange: ClosedRange<Double> = 10...24

    /// 0 at the most see-through setting, 1 at solid.
    static func weight(_ opacity: Double) -> Double {
        (min(max(opacity, opacityRange.lowerBound), opacityRange.upperBound) - opacityRange.lowerBound)
            / (opacityRange.upperBound - opacityRange.lowerBound)
    }

    /// The frosted layer fades with the setting too. It used to stay fully
    /// frosted at every value, so the slider barely changed anything visible.
    /// The light blur behind the panel. None in the bottom third of the
    /// slider (the meeting stays sharp behind it), then growing gently. A fixed floor kept the panel frosted at every setting.
    static func materialOpacity(_ opacity: Double) -> Double {
        // None up to 60%, then gentle, capped at 0.5: even at Solid the
        // panel reads as a calm surface, never as frosted glass.
        min(0.5, max(0, (weight(opacity) - 0.5) * 1.0))
    }

    /// The flat surface colour's strength: clearly see-through at the low end,
    /// near-solid at the top, so the slider visibly changes the panel.
    static func surfaceAlpha(_ opacity: Double) -> Double {
        0.08 + weight(opacity) * 0.66
    }

    /// The transcript and answer columns' own backing. The slider mostly
    /// changes the panel around them; the text itself keeps a floor that
    /// stays readable over a busy page (a 14% backing at the low end left
    /// light-mode text mixed into the dashboard behind it).
    ///
    /// Floor 0.58 (was 0.34): at the default setting a 0.41 backing let a chat
    /// or slide behind the panel read through the answer, word for word. The
    /// panel around the cards stays see-through; only the text gets a calm,
    /// near-solid page.
    ///
    /// Raised again (2026-11-12): the backing is the only thing between the
    /// answer and whatever the window sits on, so at the lowest slider value it
    /// must still hold body text at 7:1 over a white or black page behind it
    /// (see `OverlayContrastTests`).
    static func readingSurfaceAlpha(_ opacity: Double) -> Double {
        0.84 + weight(opacity) * 0.12
    }

    /// Light mode needs more: dark text over a light, busy page has less
    /// contrast to spare than light text over a dark one. The 0.84 floor made
    /// the lowest settings look almost opaque, so the cards barely changed with
    /// the slider; the blur from `readingBlurOpacity` now carries legibility.
    static func readingSurfaceAlpha(_ opacity: Double, colorScheme: ColorScheme) -> Double {
        colorScheme == .dark ? readingSurfaceAlpha(opacity) : min(0.97, 0.88 + weight(opacity) * 0.09)
    }

    /// A light blur behind the reading cards, strongest where the card is most
    /// see-through: that is what keeps text readable over a busy page now that
    /// the tint is thinner, and it fades out as the tint takes over.
    static func readingBlurOpacity(_ opacity: Double) -> Double {
        0.85 - weight(opacity) * 0.6
    }

    /// The bar-only capsule in light mode: dark ink needs a light page under it
    /// over a dark wallpaper while staying see-through glass. 0.37 at the default, up to 0.5.
    static func lightBarAlpha(_ opacity: Double) -> Double {
        0.34 + weight(opacity) * 0.16
    }

    /// Cards drawn on the overlay (the post-meeting report). Mostly solid so the
    /// report reads clearly (a thin card let the page behind show through),
    /// easing slightly as the slider goes down.
    static func cardAlpha(_ opacity: Double) -> Double {
        0.92 + weight(opacity) * 0.08
    }

    /// What the post-meeting report sits on. Its title and date are drawn straight on the
    /// overlay, which is see-through by default, so dark text could land on a dark page (and
    /// light text on a light one). Near-solid at every slider position keeps them readable.
    static func reportBackdropAlpha(_ opacity: Double, colorScheme: ColorScheme) -> Double {
        0.9 + weight(opacity) * 0.08
    }

    static func tint(opacity: Double, colorScheme: ColorScheme, increasedContrast: Bool) -> Color {
        let weight = weight(opacity)
        let boost = increasedContrast ? 0.14 : 0
        if colorScheme == .dark {
            return .black.opacity(0.08 + weight * 0.26 + boost)   // 0.95 → 0.31
        }
        return .white.opacity(0.06 + weight * 0.24 + boost)       // 0.95 → 0.28
    }
}

/// The overlay's surface: a flat charcoal (or paper, in light mode) with a
/// light blur behind it, both following the opacity slider. Liquid Glass was
/// tried here and read as warped, smeared "liquid" over a video call: its
/// refraction and heavy frost cannot be turned down far enough.
struct MeetingFlowOverlayGlass: ViewModifier {
    let cornerRadius: CGFloat
    /// True while the overlay body (answer, transcript) is on screen: the one
    /// surface then carries the reading backing, so text never depends on what
    /// is behind the window. The bar-only capsule keeps the slider's range.
    var readsText: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            // Reduce Transparency asks for a solid surface, not lighter glass.
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
        } else {
            let boost = colorSchemeContrast == .increased ? 0.12 : 0
            let sliderAlpha = min(1, OverlaySurface.surfaceAlpha(overlayOpacity) + boost)
            // Light mode: the bar's ink is dark, so a 20% paper tint over a dark
            // wallpaper left dark text on grey. The bar keeps a near-opaque paper
            // floor and a blur; the dark scheme is unchanged (light ink on dark).
            let lightBarFloor = colorScheme == .light && !readsText
            let alpha = readsText
                ? max(sliderAlpha, OverlaySurface.readingSurfaceAlpha(overlayOpacity, colorScheme: colorScheme))
                : (lightBarFloor ? max(sliderAlpha, OverlaySurface.lightBarAlpha(overlayOpacity)) : sliderAlpha)
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                            .opacity(lightBarFloor ? 0.25 : OverlaySurface.materialOpacity(overlayOpacity))
                        shape.fill(colorScheme == .dark
                                   ? Color(red: 0.09, green: 0.095, blue: 0.11).opacity(alpha)
                                   : Color(red: 0.97, green: 0.97, blue: 0.98).opacity(alpha))
                    }
                }
                .overlay {
                    if !lightBarFloor {
                        shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.12), lineWidth: 0.75)
                    }
                }
        }
    }
}

/// A native Liquid Glass surface for grouped content such as settings and
/// pricing cards. The fallback remains appearance-aware on macOS 14 and 15.
struct MeetingFlowRoundedGlass: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            // A private container prevents neighboring cards in dense grids
            // from morphing into one another while preserving native glass.
            GlassEffectContainer(spacing: 0) {
                if let tint {
                    content.glassEffect(
                        .regular.tint(tint),
                        in: .rect(cornerRadius: cornerRadius)
                    )
                } else {
                    content.glassEffect(
                        .regular,
                        in: .rect(cornerRadius: cornerRadius)
                    )
                }
            }
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.48))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                }
        }
    }
}

/// Uses the platform button treatment on macOS 27 while preserving native
/// bordered buttons on the app's older supported systems.
struct MeetingFlowGlassButtonStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .tint(.brandOrange)
            } else {
                content.buttonStyle(.bordered)
            }
        } else if prominent {
            content
                .buttonStyle(.borderedProminent)
                .tint(.brandOrange)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

extension View {
    func meetingFlowCapsuleGlass(isInteractive: Bool = true) -> some View {
        modifier(MeetingFlowCapsuleGlass(isInteractive: isInteractive))
    }

    func meetingFlowCircleGlass(isInteractive: Bool = true) -> some View {
        modifier(MeetingFlowCircleGlass(isInteractive: isInteractive))
    }

    func meetingFlowOverlayGlass(cornerRadius: CGFloat, readsText: Bool = false) -> some View {
        modifier(MeetingFlowOverlayGlass(cornerRadius: cornerRadius, readsText: readsText))
    }

    func meetingFlowRoundedGlass(cornerRadius: CGFloat, tint: Color? = nil) -> some View {
        modifier(MeetingFlowRoundedGlass(cornerRadius: cornerRadius, tint: tint))
    }

    func meetingFlowGlassButtonStyle(prominent: Bool = false) -> some View {
        modifier(MeetingFlowGlassButtonStyle(prominent: prominent))
    }
}


/// The transcript and answer columns' own backing: a thin tint over a light
/// blur whose strength follows the Window Opacity setting (see `OverlaySurface`).
struct OverlayReadingSurface: View {
    var cornerRadius: CGFloat = 12
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let alpha = reduceTransparency ? 1 : OverlaySurface.readingSurfaceAlpha(overlayOpacity, colorScheme: colorScheme)
        ZStack {
            if !reduceTransparency {
                shape.fill(.ultraThinMaterial).opacity(OverlaySurface.readingBlurOpacity(overlayOpacity))
            }
            shape.fill(colorScheme == .dark ? Color.black.opacity(alpha) : Color.white.opacity(alpha))
        }
    }
}


// MARK: - Overlay appearance and ink

/// `overlayAppearance`: `dark` (default) renders the whole overlay window in
/// the dark colour scheme whatever the system setting; `system` follows it.
enum OverlayAppearance: String, CaseIterable, Identifiable {
    case dark, system

    static let storageKey = "overlayAppearance"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: "Dark"
        case .system: "Match system"
        }
    }

    static func current(defaults: UserDefaults = .standard) -> OverlayAppearance {
        defaults.string(forKey: storageKey).flatMap(OverlayAppearance.init(rawValue:)) ?? .system
    }

    /// The window appearance to force; nil follows the system.
    var nsAppearance: NSAppearance? {
        self == .dark ? NSAppearance(named: .darkAqua) : nil
    }

    var colorScheme: ColorScheme? { self == .dark ? .dark : nil }
}

/// Explicit text colours for the overlay and bar. Secondary text used `.secondary`
/// or `.primary` at low opacity, whose contrast depends on what is behind the
/// window; these are fixed per colour scheme and checked against the reading
/// backing in `OverlayContrastTests` (>= 4.5:1; body text >= 7:1).
enum OverlayInk {
    struct RGB: Equatable {
        let r: Double, g: Double, b: Double
        var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
    }

    /// Body text on the reading backing.
    static func primaryRGB(dark: Bool) -> RGB { dark ? RGB(r: 0.96, g: 0.96, b: 0.97) : RGB(r: 0.07, g: 0.07, b: 0.09) }
    /// Q line, pager, status chip, keycap text, moment row, ticker (old words).
    static func secondaryRGB(dark: Bool) -> RGB { dark ? RGB(r: 0.82, g: 0.82, b: 0.85) : RGB(r: 0.22, g: 0.22, b: 0.26) }
    /// Words being spoken now: brighter than the committed ones.
    /// Keycap text sits on the quiet button fill and its own cap fill, which
    /// together are lighter than the bare panel, so it is a step brighter.
    static func keycapRGB(dark: Bool) -> RGB { dark ? RGB(r: 0.97, g: 0.97, b: 0.98) : RGB(r: 0.12, g: 0.12, b: 0.15) }
    static func keycap(_ scheme: ColorScheme) -> Color { keycapRGB(dark: scheme == .dark).color }
    static func liveRGB(dark: Bool) -> RGB { primaryRGB(dark: dark) }
    /// The backing colours at full strength (the panel's flat tint).
    static func backingRGB(dark: Bool) -> RGB { dark ? RGB(r: 0.09, g: 0.095, b: 0.11) : RGB(r: 0.97, g: 0.97, b: 0.98) }

    static func primary(_ scheme: ColorScheme) -> Color { primaryRGB(dark: scheme == .dark).color }
    static func secondary(_ scheme: ColorScheme) -> Color { secondaryRGB(dark: scheme == .dark).color }
    static func live(_ scheme: ColorScheme) -> Color { liveRGB(dark: scheme == .dark).color }

    /// Quiet button fill on the bar: a flat tint, not glass.
    static func quietFill(_ scheme: ColorScheme, hovered: Bool = false) -> Color {
        Color.primary.opacity(scheme == .dark ? (hovered ? 0.16 : 0.10) : (hovered ? 0.12 : 0.07))
    }

    // MARK: Contrast maths (WCAG 2.x)

    static func relativeLuminance(_ c: RGB) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    static func contrastRatio(_ a: RGB, _ b: RGB) -> Double {
        let la = relativeLuminance(a), lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `backing` laid over `behind` at `alpha`, in sRGB (what the eye gets from
    /// the flat tint over an arbitrary window colour).
    static func composite(_ backing: RGB, alpha: Double, over behind: RGB) -> RGB {
        RGB(r: backing.r * alpha + behind.r * (1 - alpha),
            g: backing.g * alpha + behind.g * (1 - alpha),
            b: backing.b * alpha + behind.b * (1 - alpha))
    }
}

/// The overlay's root: forces the dark scheme unless the user matches the system.
struct OverlayRootView: View {
    @AppStorage(OverlayAppearance.storageKey) private var appearanceRaw = OverlayAppearance.system.rawValue

    var body: some View {
        UnifiedView()
            .preferredColorScheme((OverlayAppearance(rawValue: appearanceRaw) ?? .system).colorScheme)
    }
}
