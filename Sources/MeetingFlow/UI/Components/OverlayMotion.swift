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
    /// How far a newly arrived word settles upward while it resolves.
    static let wordRise: CGFloat = 2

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

    /// A fade that un-blurs in place (no travel): bridges two states of one surface.
    static var blurIn: AnyTransition {
        .modifier(
            active: BlurFade(opacity: 0, blur: OverlayMotion.swapBlur, offsetY: 0),
            identity: BlurFade(opacity: 1, blur: 0, offsetY: 0)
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
/// arrives, it only finishes resolving over `OverlayMotion.wordReveal`.
///
/// `.prefix` suits an append-only stream (an AI answer): anything after the
/// first changed character is fresh. `.words` suits a speech recognizer, which
/// revises words in the middle of its hypothesis ("Okay" → "Ok", "to" → "two"):
/// only the words that actually changed resolve again. Treating everything after
/// the first change as new re-faded the whole caption on every revision.
@MainActor
final class TextArrivalTracker {
    enum Granularity {
        case prefix
        case words
    }

    struct Segment: Equatable {
        /// Character offsets in the rendered string: `start..<end`.
        let start: Int
        let end: Int
        let arrivedAt: Date
    }

    private let granularity: Granularity
    private var previous: [Character] = []
    private var previousWords: [String] = []
    private var wordArrivals: [Date?] = []
    private(set) var segments: [Segment] = []

    init(granularity: Granularity = .prefix) {
        self.granularity = granularity
    }

    /// Until when the text is still resolving; the timeline redraws densely
    /// only before this.
    var revealingUntil: Date {
        (segments.map(\.arrivedAt).max() ?? .distantPast).addingTimeInterval(OverlayMotion.wordReveal)
    }

    func update(_ text: String, now: Date = Date()) -> [Segment] {
        let current = Array(text)
        guard current != previous else { return segments }
        defer { previous = current }
        switch granularity {
        case .prefix: return updatePrefix(current, now: now)
        case .words: return updateWords(text, now: now)
        }
    }

    private func updatePrefix(_ current: [Character], now: Date) -> [Segment] {
        let shared = zip(previous, current).prefix { $0 == $1 }.count
        var starts = segments.filter { $0.start < shared }
        // Arrivals that have fully resolved no longer need their own run.
        starts.removeAll { now.timeIntervalSince($0.arrivedAt) > OverlayMotion.wordReveal }
        if current.count > shared, !previous.isEmpty {
            starts.append(Segment(start: shared, end: current.count, arrivedAt: now))
        }
        // Each run reaches the next one, or the end of the text.
        segments = starts.enumerated().map { position, segment in
            let end = position + 1 < starts.count ? starts[position + 1].start : current.count
            return Segment(start: segment.start, end: end, arrivedAt: segment.arrivedAt)
        }
        return segments
    }

    private func updateWords(_ text: String, now: Date) -> [Segment] {
        let tokens = Self.wordTokens(text)
        let words = tokens.map { $0.key }
        var arrivals = [Date?](repeating: nil, count: tokens.count)

        if !previousWords.isEmpty {
            let difference = words.difference(from: previousWords)
            var inserted = Set<Int>()
            var removed = Set<Int>()
            for change in difference {
                switch change {
                case .insert(let offset, _, _): inserted.insert(offset)
                case .remove(let offset, _, _): removed.insert(offset)
                }
            }
            // Unchanged words keep their arrival, in order; the rest are new.
            let keptPrevious = previousWords.indices.filter { !removed.contains($0) }
            let keptCurrent = words.indices.filter { !inserted.contains($0) }
            for (from, to) in zip(keptPrevious, keptCurrent) {
                arrivals[to] = wordArrivals.indices.contains(from) ? wordArrivals[from] : nil
            }
            for index in inserted { arrivals[index] = now }
            arrivals = arrivals.map { arrival in
                arrival.flatMap { now.timeIntervalSince($0) > OverlayMotion.wordReveal ? nil : $0 }
            }
        }

        previousWords = words
        wordArrivals = arrivals

        var built: [Segment] = []
        for (token, arrival) in zip(tokens, arrivals) {
            guard let arrival else { continue }
            if let last = built.last, last.end == token.range.lowerBound, last.arrivedAt == arrival {
                built[built.count - 1] = Segment(start: last.start, end: token.range.upperBound, arrivedAt: arrival)
            } else {
                built.append(Segment(start: token.range.lowerBound, end: token.range.upperBound, arrivedAt: arrival))
            }
        }
        segments = built
        return segments
    }

    /// A word with the spaces after it, as character offsets; `key` is the
    /// word alone, so a trailing space appearing is not a change.
    private static func wordTokens(_ text: String) -> [(key: String, range: Range<Int>)] {
        var tokens: [(key: String, range: Range<Int>)] = []
        var word = ""
        var start = 0
        var offset = 0
        var inSpace = false
        for character in text {
            if character.isWhitespace {
                inSpace = true
            } else if inSpace {
                if !word.isEmpty { tokens.append((word, start..<offset)) }
                word = ""
                start = offset
                inSpace = false
            }
            if !character.isWhitespace { word.append(character) }
            offset += 1
        }
        if !word.isEmpty || offset > start { tokens.append((word, start..<offset)) }
        return tokens
    }

    func reset() {
        previous = []
        previousWords = []
        wordArrivals = []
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

        var text = Text("")
        var cursor = 0
        for segment in segments {
            let start = min(max(cursor, segment.start), count)
            let end = min(segment.end, count)
            guard end > start else { continue }
            if start > cursor {
                text = text + Text(AttributedString(attributed[index(cursor)..<index(start)]))
            }
            let slice = AttributedString(attributed[index(start)..<index(end)])
            text = text + Text(slice).customAttribute(WordArrival(time: segment.arrivedAt))
            cursor = end
        }
        if cursor < count {
            text = text + Text(AttributedString(attributed[index(cursor)..<attributed.endIndex]))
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
                // Settles up into the line by a hair, so a word reads as
                // arriving rather than as a flash of the same glyphs.
                copy.translateBy(x: 0, y: (1 - eased) * OverlayMotion.wordRise)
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

// MARK: - Press feedback

/// Press feedback for bare icon and text controls that have no chrome of their
/// own (`.plain` gives no pressed state at all). Scale stays subtle because
/// these are small targets used many times a day; reduced motion swaps the
/// scale for a dim, like `PillButtonStyle`.
struct OverlayPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(OverlayMotion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == OverlayPressStyle {
    static var overlayPress: OverlayPressStyle { OverlayPressStyle() }
}

// MARK: - Copy confirmation

/// The "Copy" → "Copied" beat, shared so every copy button confirms the same
/// way and puts itself back. A second copy inside the hold restarts the clock
/// instead of being cut short by the first one's timer.
@MainActor @Observable
final class CopyConfirmation {
    private let hold: Duration

    private(set) var isShown = false
    private var resetTask: Task<Void, Never>?

    init(hold: Duration = .milliseconds(1500)) {
        self.hold = hold
    }

    func flash() {
        isShown = true
        resetTask?.cancel()
        resetTask = Task { [weak self, hold] in
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            self?.isShown = false
        }
    }

    /// Back to idle at once, for when the copied text is no longer what is on screen.
    func reset() {
        resetTask?.cancel()
        isShown = false
    }
}

/// Icon + word for a copy button. The check replaces the copy glyph in place
/// and the word swaps with the same blur-fade as every other text swap; the
/// button resizes on the same curve instead of jumping to the new width.
struct CopyConfirmationLabel: View {
    let isCopied: Bool
    let idle: String
    var done: String = "Copied"
    var spacing: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Both states are laid out invisibly so the capsule keeps the width of the longer one: "Copy" to
        // "Copied" used to resize it and shove everything beside it.
        HStack(spacing: spacing) {
            ZStack {
                Image(systemName: "doc.on.doc").opacity(0)
                Image(systemName: "checkmark").opacity(0)
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            ZStack {
                Text(idle).opacity(0)
                Text(done).opacity(0)
                Text(isCopied ? done : idle)
                    .id(isCopied)
                    .transition(reduceMotion ? .opacity : .textSwap)
            }
        }
        .animation(OverlayMotion.swap(OverlayMotion.quick), value: isCopied)
    }
}
