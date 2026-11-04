import Foundation

/// Where each streaming lane of a meeting stands: required, opening,
/// confirmed, closed to save cost, or reopening.
///
/// A lane is one socket per capture source. The set is live only once every
/// required lane has confirmed; until then, and after any lane is lost, the
/// batch path keeps transcribing. Times are passed in, so every transition can
/// be exercised without a meeting, a socket or a clock.
///
/// `STTService` owns the sockets and the async work; this type owns only the
/// state those steps read and change.
struct StreamingLaneSet {
    /// Lanes this meeting streams.
    private(set) var required = Set<AudioSource>()
    /// Lanes whose socket is opening. Their audio already goes to the socket:
    /// routing it to the batch engine until the relay answered split the
    /// meeting's first sentence in two, half on each engine, 2–3s apart.
    private(set) var starting = Set<AudioSource>()
    private(set) var connected = Set<AudioSource>()
    /// Every required lane has confirmed. False on any failure, so a dead
    /// socket never swallows audio with the batch fallback disabled.
    private(set) var isLive = false
    /// Lanes closed to save cost. Separate from `connected` so a suspension is
    /// never mistaken for a failure.
    private(set) var suspended = Set<AudioSource>()
    /// Lanes whose resume is still opening, so a second one is not launched.
    private(set) var resuming = Set<AudioSource>()
    /// Seconds lanes spent closed to save cost, for the meeting report.
    private(set) var suspendedSeconds: TimeInterval = 0

    /// When each lane last carried speech, per the local VAD, which runs on
    /// every chunk whether or not the socket is open.
    private var lastSpeechAt: [AudioSource: Date] = [:]
    private var suspendStartedAt: [AudioSource: Date] = [:]
    /// When each lane's current socket opened. The relay ends a socket at 110s,
    /// so each lane is recycled on its own clock.
    private var openedAt: [AudioSource: Date] = [:]

    /// Anything to tear down.
    var isEmpty: Bool { !isLive && required.isEmpty && connected.isEmpty }

    /// A lane whose audio goes to its socket: confirmed, or still opening.
    func routesToSocket(_ source: AudioSource) -> Bool {
        connected.contains(source) || starting.contains(source)
    }

    /// Open lanes, neither closed nor reopening: the ones idle and age rules apply to.
    var openLanes: [AudioSource] {
        required.filter { !suspended.contains($0) && !resuming.contains($0) }.sorted { $0.rawValue < $1.rawValue }
    }

    // MARK: - Opening and losing lanes

    /// A new lane set is opening. It starts unsuspended; the idle audit closes
    /// any lane still quiet within one threshold.
    mutating func begin(_ sources: Set<AudioSource>, at now: Date) {
        required = sources
        connected.removeAll()
        starting = sources
        isLive = false
        suspended.removeAll()
        resuming.removeAll()
        suspendStartedAt.removeAll()
        lastSpeechAt.removeAll()
        for source in sources {
            lastSpeechAt[source] = now
            openedAt[source] = now
        }
    }

    /// Opening the sockets failed before any confirmed.
    mutating func failToOpen() {
        isLive = false
        connected.removeAll()
    }

    /// A lane's socket confirmed. True when this made the whole set live.
    mutating func confirm(_ source: AudioSource) -> Bool {
        guard required.contains(source) else { return false }
        starting.remove(source)
        connected.insert(source)
        guard connected.isSuperset(of: required), !isLive else { return false }
        isLive = true
        return true
    }

    /// A lane's socket died. The set is no longer live.
    mutating func lose(_ source: AudioSource) {
        connected.remove(source)
        isLive = false
    }

    /// Every lane closes. Returns the lanes that were required.
    mutating func closeAll(at now: Date) -> Set<AudioSource> {
        isLive = false
        connected.removeAll()
        starting.removeAll()
        for (_, startedAt) in suspendStartedAt {
            suspendedSeconds += now.timeIntervalSince(startedAt)
        }
        suspendStartedAt.removeAll()
        suspended.removeAll()
        resuming.removeAll()
        openedAt.removeAll()
        let sources = required
        required.removeAll()
        return sources
    }

    // MARK: - Idle suspension and recycling

    /// The local VAD heard speech on `source`. True when the lane is closed
    /// and should reopen.
    mutating func hearSpeech(on source: AudioSource, at now: Date) -> Bool {
        lastSpeechAt[source] = now
        return suspended.contains(source)
    }

    /// Idle is counted from when the lane last went live as well as from the
    /// last speech: a resume the relay took 15s+ to admit has only just flushed
    /// the sentence that woke it, and the provider has not answered yet.
    func isIdle(_ source: AudioSource, at now: Date, preservingConversationContext: Bool = false) -> Bool {
        var lastSpeech = lastSpeechAt[source] ?? now
        if preservingConversationContext, source == .systemAudio {
            lastSpeech = max(lastSpeech, lastSpeechAt[.microphone] ?? .distantPast)
        }
        return Self.isIdle(now: now, lastSpeechAt: lastSpeech, liveSince: openedAt[source])
    }

    static func isIdle(now: Date, lastSpeechAt: Date, liveSince: Date?) -> Bool {
        let idleSince = max(lastSpeechAt, liveSince ?? .distantPast)
        return now.timeIntervalSince(idleSince) >= AppConfig.fluxIdleSuspendSeconds
    }

    /// Close a lane to stop the meter (idle, or muted in the call). The time
    /// it stays closed counts as saved.
    mutating func suspendToSave(_ source: AudioSource, at now: Date) {
        suspended.insert(source)
        suspendStartedAt[source] = now
        openedAt.removeValue(forKey: source)
    }

    /// Whether a lane is due to be reopened before the relay's 110-second
    /// limit ends it: old enough, and in a gap in speech unless the deadline is
    /// close. `turnOpen` is whether the provider still has a turn in progress.
    func recycleAge(of source: AudioSource, at now: Date, turnOpen: Bool) -> (age: TimeInterval, midSpeech: Bool)? {
        guard let opened = openedAt[source] else { return nil }
        let age = now.timeIntervalSince(opened)
        guard age >= AppConfig.fluxLaneRecycleSeconds else { return nil }
        let lastSpeech = lastSpeechAt[source] ?? .distantPast
        let midSpeech = turnOpen || now.timeIntervalSince(lastSpeech) < 1.0
        guard !midSpeech || age >= AppConfig.fluxLaneRecycleDeadlineSeconds else { return nil }
        return (age, midSpeech)
    }

    /// Close a lane only to reopen it at once on a fresh socket. Not a saving.
    mutating func suspendToRecycle(_ source: AudioSource) {
        suspended.insert(source)
        openedAt.removeValue(forKey: source)
    }

    // MARK: - Reopening

    /// Start reopening a closed lane. False when it is not closed or is
    /// already reopening.
    mutating func beginResume(_ source: AudioSource, at now: Date) -> Bool {
        guard suspended.contains(source), !resuming.contains(source) else { return false }
        resuming.insert(source)
        if let startedAt = suspendStartedAt.removeValue(forKey: source) {
            suspendedSeconds += now.timeIntervalSince(startedAt)
        }
        return true
    }

    /// The lane's socket reopened.
    mutating func finishResume(_ source: AudioSource, at now: Date) {
        suspended.remove(source)
        resuming.remove(source)
        openedAt[source] = now
    }

    /// Whoever closed the lane while it reopened owns what follows.
    mutating func cancelResume(_ source: AudioSource) {
        resuming.remove(source)
    }

    /// The lane could not reopen; the caller hands the path back to batch.
    mutating func failResume(_ source: AudioSource) {
        resuming.remove(source)
        suspended.remove(source)
    }
}
