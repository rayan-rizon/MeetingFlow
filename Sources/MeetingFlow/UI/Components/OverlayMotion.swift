import QuartzCore
import SwiftUI

// MARK: - Motion tokens

/// One motion scale for the live overlay, so the window edge, the answer card
/// and the text inside it move with the same timing instead of each picking its
/// own spring.
///
/// Values follow the transitions.dev token scale: surfaces (resize, open,
/// close) use the smooth ease-out curve; in-place swaps use ease-in-out; loops
/// are linear. An ease-out curve also matters for resizes that restart while a
/// previous one is running (an answer streaming in line by line): each restart
/// begins at full speed from where the edge already is, so growth reads as one
/// continuous motion instead of a series of stalls.
enum OverlayMotion {
    /// Sequencing beat: lets one motion start before the next.
    static let micro: TimeInterval = 0.08
    /// Text swap (status line, thinking phrase).
    static let quick: TimeInterval = 0.15
    /// Icon swap, card and window resize.
    static let fast: TimeInterval = 0.28
    /// Panel close, earlier-answer card settling.
    static let medium: TimeInterval = 0.35
    /// Skeleton → content reveal, panel open.
    static let slow: TimeInterval = 0.4
    /// How long a newly arrived word takes to resolve.
    static let wordReveal: TimeInterval = 0.35

    /// Travel for an in-place text swap.
    static let swapDistance: CGFloat = 4
    /// Travel for a card entering a list.
    static let enterDistance: CGFloat = 8
    /// Pre-blur for swaps and reveals.
    static let swapBlur: CGFloat = 2

    /// `cubic-bezier(0.22, 1, 0.36, 1)`.
    static func surface(_ duration: TimeInterval = fast) -> Animation {
        .timingCurve(0.22, 1, 0.36, 1, duration: duration)
    }

    /// The AppKit twin of `surface`, for `NSAnimationContext` and layer animations.
    static var surfaceTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
    }

    static func swap(_ duration: TimeInterval = quick) -> Animation {
        .easeInOut(duration: duration)
    }

    /// Press and release of a control. Critically damped: an under-damped
    /// spring overshoots past full size on release, so the button wobbles
    /// after every click. Bounce belongs to gestures that carried momentum.
    static let press: Animation = .spring(response: 0.2, dampingFraction: 1)

    /// Hover in and out. Also critically damped — a pointer entering a button
    /// has no momentum to overshoot with.
    static let hover: Animation = .spring(response: 0.25, dampingFraction: 1)

    /// Starting scale for a badge or small control appearing in place. Never
    /// zero: growing from nothing reads as the element being inflated rather
    /// than arriving, and the first frames are an unreadable speck.
    static let badgeScale: CGFloat = 0.92
}

// MARK: - Blur-fade transitions

private struct BlurFade: ViewModifier {
    let opacity: Double
    let blur: CGFloat
    let offsetY: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .blur(radius: blur)
            .offset(y: offsetY)
    }
}

extension AnyTransition {
    /// Old line leaves upward through a small blur while the new one rises in
    /// from below. Symmetric, so it reads as one swap rather than two motions.
    static var textSwap: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: BlurFade(opacity: 0, blur: OverlayMotion.swapBlur, offsetY: OverlayMotion.swapDistance),
                identity: BlurFade(opacity: 1, blur: 0, offsetY: 0)
            ),
            removal: .modifier(
                active: BlurFade(opacity: 0, blur: OverlayMotion.swapBlur, offsetY: -OverlayMotion.swapDistance),
                identity: BlurFade(opacity: 1, blur: 0, offsetY: 0)
            )
        )
    }

    /// A card or block arriving: rises a short distance and un-blurs. Leaves
    /// with a plain quick fade — an exit should get out of the way.
    static var revealRise: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: BlurFade(opacity: 0, blur: OverlayMotion.swapBlur, offsetY: OverlayMotion.enterDistance),
                identity: BlurFade(opacity: 1, blur: 0, offsetY: 0)
            ),
            removal: .opacity
        )
    }

    /// A row arriving in a live list: rises in like `revealRise`, but leaves
    /// instantly — when a live line is committed, its replacement takes the
    /// same spot and a fade would show the sentence twice.
    ///
    /// The fade waits one beat so the rows below have started moving: arriving
    /// in the same frame drew the new line over the one it displaces.
    static var arrive: AnyTransition {
        .asymmetric(
            insertion: AnyTransition.modifier(
                active: BlurFade(opacity: 0, blur: OverlayMotion.swapBlur, offsetY: -OverlayMotion.enterDistance),
                identity: BlurFade(opacity: 1, blur: 0, offsetY: 0)
            )
            .animation(.easeInOut(duration: OverlayMotion.fast).delay(OverlayMotion.micro)),
            removal: .identity
        )
    }

    /// A badge or small control appearing in place (status chips, pill buttons).
    static var badge: AnyTransition {
        .opacity.combined(with: .scale(scale: OverlayMotion.badgeScale))
    }

    /// Cross-blur for a placeholder handing over to real content in the same slot.
    static var crossBlur: AnyTransition {
        .modifier(
            active: BlurFade(opacity: 0, blur: OverlayMotion.swapBlur, offsetY: 0),
            identity: BlurFade(opacity: 1, blur: 0, offsetY: 0)
        )
    }
}

// MARK: - Smooth height

private struct SmoothHeight: ViewModifier {
    let duration: TimeInterval
    @State private var height: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                guard let current = height, !reduceMotion else {
                    height = newHeight
                    return
                }
                guard abs(current - newHeight) > 0.5 else { return }
                // Only the frame animates. The text itself is never part of this
                // transaction, so it is not cross-faded while it streams.
                withAnimation(OverlayMotion.surface(duration)) {
                    height = newHeight
                }
            }
            .frame(height: height, alignment: .top)
            .clipped()
    }
}

extension View {
    /// Tweens the view's height when its content grows or shrinks, instead of
    /// jumping a whole line at a time. Content is laid out at full size and
    /// revealed by the growing frame, so nothing reflows mid-animation.
    func smoothHeight(duration: TimeInterval = OverlayMotion.fast) -> some View {
        modifier(SmoothHeight(duration: duration))
    }
}

// MARK: - Word reveal

/// Remembers when each part of a growing string arrived, so newly streamed
/// words can resolve into place (opacity + a 1pt blur) while everything
/// already on screen stays put.
///
/// Words are never delayed: a chunk is laid out and readable on the frame it
/// arrives, it only finishes resolving over `OverlayMotion.wordReveal`. A
/// revised tail (a speech recognizer changing its mind) re-resolves from the
/// first changed character.
@MainActor
final class TextArrivalTracker {
    struct Segment: Equatable {
        /// Character offset in the rendered string where this arrival starts.
        let start: Int
        let arrivedAt: Date
    }

    private var previous: [Character] = []
    private(set) var segments: [Segment] = []

    /// Until when the text is still resolving; the timeline redraws densely
    /// only before this.
    var revealingUntil: Date {
        (segments.last?.arrivedAt ?? .distantPast).addingTimeInterval(OverlayMotion.wordReveal)
    }

    func update(_ text: String, now: Date = Date()) -> [Segment] {
        let current = Array(text)
        guard current != previous else { return segments }

        let shared = zip(previous, current).prefix { $0 == $1 }.count
        segments.removeAll { $0.start >= shared }
        // Arrivals that have fully resolved no longer need their own run.
        segments.removeAll { now.timeIntervalSince($0.arrivedAt) > OverlayMotion.wordReveal }
        if current.count > shared, !previous.isEmpty {
            segments.append(Segment(start: shared, arrivedAt: now))
        }
        previous = current
        return segments
    }

    func reset() {
        previous = []
        segments = []
    }
}

/// Redraws every frame while words are resolving, then drops to `idlePeriod`
/// (a caret blink, or effectively never).
struct RevealTimelineSchedule: TimelineSchedule {
    let denseUntil: Date
    let idlePeriod: TimeInterval

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next = startDate
        let dense = mode == .normal
        return AnyIterator {
            let current = next
            next = (dense && current < denseUntil)
                ? current.addingTimeInterval(1.0 / 60.0)
                : current.addingTimeInterval(idlePeriod)
            return current
        }
    }
}

enum RevealText {
    /// Splits `attributed` at each arrival so the fresh runs can be drawn with
    /// a fade. Settled text stays one run.
    static func build(_ attributed: AttributedString, segments: [TextArrivalTracker.Segment]) -> Text {
        guard #available(macOS 15.0, *), !segments.isEmpty else { return Text(attributed) }

        let characters = attributed.characters
        let count = characters.count
        func index(_ offset: Int) -> AttributedString.Index {
            characters.index(attributed.startIndex, offsetBy: min(max(0, offset), count))
        }

        var text = Text(AttributedString(attributed[attributed.startIndex..<index(segments[0].start)]))
        for (position, segment) in segments.enumerated() {
            let end = position + 1 < segments.count ? segments[position + 1].start : count
            guard end > segment.start else { continue }
            let slice = AttributedString(attributed[index(segment.start)..<index(end)])
            text = text + Text(slice).customAttribute(WordArrival(time: segment.arrivedAt))
        }
        return text
    }

    /// Draws fresh runs resolving in; everything else is drawn as is. On
    /// macOS 14 text is simply drawn — no renderer API.
    @ViewBuilder
    static func render(_ text: Text, now: Date, reduceMotion: Bool) -> some View {
        if #available(macOS 15.0, *), !reduceMotion {
            text.textRenderer(WordRevealRenderer(now: now))
        } else {
            text
        }
    }
}

@available(macOS 15.0, *)
private struct WordArrival: TextAttribute {
    let time: Date
}

@available(macOS 15.0, *)
private struct WordRevealRenderer: TextRenderer {
    let now: Date

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let arrival = run[WordArrival.self] else {
                    context.draw(run)
                    continue
                }
                let progress = min(1, max(0, now.timeIntervalSince(arrival.time) / OverlayMotion.wordReveal))
                guard progress < 1 else {
                    context.draw(run)
                    continue
                }
                // Same ease-out as the surfaces: resolves quickly, settles softly.
                let eased = 1 - pow(1 - progress, 3)
                var copy = context
                copy.opacity = 0.15 + 0.85 * eased
                copy.addFilter(.blur(radius: (1 - eased) * 1.2))
                copy.draw(run)
            }
        }
    }
}

// MARK: - Shimmer text

/// Muted text with a highlight band sweeping across the glyphs — "work is
/// happening" without a spinner.
struct ShimmerText: View {
    let text: String
    var font: Font = .system(size: 11, weight: .medium, design: .rounded)
    var period: TimeInterval = 1.8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let base = Text(text).font(font)
        if reduceMotion {
            base.foregroundStyle(.secondary)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: period) / period
                base
                    .foregroundStyle(.secondary)
                    .overlay {
                        base
                            .foregroundStyle(.primary)
                            .mask {
                                GeometryReader { geometry in
                                    let band = max(28, geometry.size.width * 0.35)
                                    LinearGradient(
                                        colors: [.clear, .white, .clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                    .frame(width: band)
                                    .offset(x: -band + (geometry.size.width + band) * phase)
                                }
                            }
                    }
            }
        }
    }
}

// MARK: - Thinking status

/// A shimmering status line that narrates the wait, swapping phrases with a
/// blurred up-and-away motion. Stops on its last phrase instead of looping, so
/// a slow answer never reads as the app going round in circles.
struct ThinkingStatusLine: View {
    let phrases: [String]
    var font: Font = .system(size: 11, weight: .medium, design: .rounded)
    var hold: TimeInterval = 1.6

    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            ShimmerText(text: phrases[index], font: font)
                .id(index)
                .transition(.textSwap)
        }
        .animation(OverlayMotion.swap(), value: index)
        .task {
            guard phrases.count > 1 else { return }
            while index < phrases.count - 1 {
                try? await Task.sleep(for: .seconds(hold))
                guard !Task.isCancelled else { return }
                if reduceMotion {
                    index += 1
                } else {
                    withAnimation(OverlayMotion.swap()) { index += 1 }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - Skeleton lines

/// Placeholder lines shaped like the answer that is about to appear, sized to
/// the answer's font so the hand-over to real text barely moves the card.
struct AnswerSkeleton: View {
    var fontSize: CGFloat = 13
    var widths: [CGFloat] = [1.0, 0.9, 0.62]
    var tint: Color = .statusInfo

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let period = 1.4
            let phase = context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: period) / period
            VStack(alignment: .leading, spacing: fontSize * 0.55) {
                ForEach(Array(widths.enumerated()), id: \.offset) { position, fraction in
                    GeometryReader { geometry in
                        let width = geometry.size.width * fraction
                        // Lines sweep a beat apart, top to bottom.
                        let linePhase = (phase - Double(position) * 0.08)
                            .truncatingRemainder(dividingBy: 1)
                        Capsule(style: .continuous)
                            .fill(tint.opacity(0.10))
                            .overlay {
                                LinearGradient(
                                    colors: [.clear, tint.opacity(0.22), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: width * 0.45)
                                .offset(x: -width * 0.45 + (width * 1.45) * (linePhase < 0 ? linePhase + 1 : linePhase))
                                .opacity(reduceMotion ? 0 : 1)
                            }
                            .clipShape(Capsule(style: .continuous))
                            .frame(width: width, height: fontSize * 0.7)
                    }
                    .frame(height: fontSize * 0.7)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
