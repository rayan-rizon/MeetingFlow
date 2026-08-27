import Combine
import Foundation

// MARK: - MemoryPressureReliefAction

/// A single piece of memory the app is willing to give back under pressure.
///
/// Modelled as data rather than as code inside the subscriber so the policy —
/// *what* is dropped at *which* level — can be asserted directly in tests
/// without a live `EventBus`, a real kernel pressure source, or any of the
/// singletons the actions ultimately touch.
public enum MemoryPressureReliefAction: String, Sendable, CaseIterable {
    /// Stop starting speculative work and cancel what is already in flight.
    case pausePrefetching

    /// Let speculative work start again.
    case resumePrefetching

    /// Drop the cached readings of the user's screen (up to 24 analyses).
    case dropScreenReadingCache

    /// Drop the follow-up/silence suggestion caches. Costs API calls to refill,
    /// so it is reserved for critical pressure.
    case dropSuggestionCaches
}

// MARK: - MemoryPressureResponder

/// Applies the app's memory-relief policy when the kernel reports pressure.
///
/// `MemoryPressureHandler` publishes `.memoryPressureChanged` and performs the
/// two cleanups it owns directly (trimming `ResponseCache`, unloading the
/// Whisper model). Everything *else* that holds droppable memory lives behind
/// a `@MainActor` singleton or an actor, so it cannot be reached from the
/// handler's utility-queue event handler without a hop. This type is that hop,
/// in one place, with the policy written down.
///
/// It is deliberately a separate object rather than more code inside
/// `MemoryPressureHandler`: the handler decides *that* pressure happened and
/// must stay cheap and synchronous on the kernel's queue; this decides what the
/// app gives up in response, which is a product question that changes far more
/// often.
///
/// Thread safety: the subscription delivers on the main queue, and
/// `lastAppliedLevel` is only touched there.
@MainActor
public final class MemoryPressureResponder {

    // MARK: - Singleton

    public static let shared = MemoryPressureResponder()
    private init() {}

    // MARK: - State

    private var cancellable: AnyCancellable?

    /// The level whose relief actions were last applied.
    ///
    /// Guards against re-running relief for a level that is already in effect.
    /// The kernel repeats `.warning` for as long as the condition holds, and
    /// `MemoryPressureHandler`'s own de-duplication only covers the window
    /// while its async cleanup is still running — a second warning arriving
    /// after that cleanup finished is published again.
    private var lastAppliedLevel: MemoryPressureLevel = .normal

    // MARK: - Policy

    /// What the app gives back at each pressure level.
    ///
    /// `.warning` gives up only work and memory that costs nothing to rebuild:
    /// speculative prefetching stops, and screen readings are dropped (they are
    /// re-read from the screen on demand, and are the largest of these by far).
    ///
    /// `.critical` additionally gives up caches that cost real money to refill.
    /// At this level the process is a candidate for termination, and a dead app
    /// mid-meeting is worse than a few repeated API calls.
    ///
    /// `.normal` lifts the restraint. It does not restore anything — dropped
    /// caches simply refill through normal use.
    /// `nonisolated` because it is a pure mapping from level to intent: it
    /// touches no state and performs no work, so requiring the main actor to
    /// ask what the policy *is* would be isolation for its own sake.
    public nonisolated static func actions(for level: MemoryPressureLevel) -> [MemoryPressureReliefAction] {
        switch level {
        case .warning:
            return [.pausePrefetching, .dropScreenReadingCache]
        case .critical:
            return [.pausePrefetching, .dropScreenReadingCache, .dropSuggestionCaches]
        case .normal:
            return [.resumePrefetching]
        }
    }

    // MARK: - Lifecycle

    /// Begin responding to pressure events. Idempotent.
    public func start() {
        guard cancellable == nil else { return }

        // Filtered before the hop, for the same reason as every other
        // subscriber here: without it this handler marshals every audio chunk
        // onto the main queue purely to pattern-match and discard it.
        cancellable = EventBus.shared.subscribe(
            filter: { event in
                if case .memoryPressureChanged = event { return true }
                return false
            }
        ) { event in
            guard case .memoryPressureChanged(let level) = event else { return }
            // `subscribe` delivers on `.main`, but its handler is a plain
            // `@Sendable` closure rather than a `@MainActor` one, so the hop
            // has to be stated for the compiler.
            Task { @MainActor in
                MemoryPressureResponder.shared.handle(level: level)
            }
        }
    }

    /// Stop responding. Any restraint currently applied is lifted first, so
    /// teardown cannot leave prefetching paused forever.
    public func stop() {
        cancellable = nil
        guard lastAppliedLevel != .normal else { return }
        lastAppliedLevel = .normal
        apply(Self.actions(for: .normal))
    }

    // MARK: - Handling

    /// - Returns: `true` if this was a real transition and relief was applied,
    ///   `false` if the level was already in effect. Returned rather than kept
    ///   private so the de-duplication itself is testable.
    @discardableResult
    func handle(level: MemoryPressureLevel) -> Bool {
        guard level != lastAppliedLevel else { return false }

        let actions = Self.actions(for: level)
        lastAppliedLevel = level

        AppLogger.app.info(
            """
            Memory relief (\(level.rawValue, privacy: .public)): \
            \(actions.map(\.rawValue).joined(separator: ", "), privacy: .public)
            """
        )
        apply(actions)
        return true
    }

    private func apply(_ actions: [MemoryPressureReliefAction]) {
        for action in actions {
            switch action {
            case .pausePrefetching:
                // `pause()` cancels in-flight tasks itself.
                Task { await PrefetchManager.shared.pause() }
            case .resumePrefetching:
                Task { await PrefetchManager.shared.resume() }
            case .dropScreenReadingCache:
                CodeAnalysisService.shared.clearAnalysisCache()
            case .dropSuggestionCaches:
                Task { await PrefetchManager.shared.clearSuggestionCaches() }
            }
        }
    }
}
