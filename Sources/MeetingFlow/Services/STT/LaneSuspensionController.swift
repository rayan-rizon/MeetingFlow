import Foundation

/// A streaming lane's socket, as suspension sees it.
protocol SuspendableLaneSocket: Sendable {
    func suspend() async
    func resume() async throws
}

/// What suspension asks of the running service.
@MainActor
protocol LaneSuspensionHost: AnyObject {
    var lanes: StreamingLaneSet { get set }
    /// The lanes are being torn down; nothing may be closed or reopened.
    var lanesAreShuttingDown: Bool { get }
    var engineDetectsEndOfTurn: Bool { get }
    var preservesConversationContext: Bool { get }
    func turnIsOpen(on source: AudioSource) -> Bool
    func laneSocket(for source: AudioSource) -> any SuspendableLaneSocket
    /// A lane could not reopen: hand the whole path back to the batch engine.
    func abandonLanes()
}

/// Closes live lanes nobody is speaking into, and reopens them.
///
/// Deepgram bills connected stream-time, so a socket held open over a silent
/// lane costs exactly as much as one carrying speech. In a two-party meeting
/// each lane is quiet for most of the call, which made live STT the single
/// largest line in the credit model by a wide margin.
///
/// A lane whose local VAD has been quiet past `fluxIdleSuspendSeconds` closes
/// its socket; the relay finalizes its lease from server time and the meter
/// stops. Speech onset reopens it and replays the pre-roll ring.
///
/// ``StreamingLaneSet`` owns the state; this owns the steps. ``audit(now:)``
/// takes its time from the caller, so a test drives it without waiting.
@MainActor
final class LaneSuspensionController {
    private weak var host: (any LaneSuspensionHost)?
    private var auditTask: Task<Void, Never>?

    init(host: any LaneSuspensionHost) {
        self.host = host
    }

    /// Two seconds is a deliberately coarse tick: suspension decisions are made
    /// against a 15-second threshold, so polling faster would only burn wakeups.
    func startAudit() {
        auditTask?.cancel()
        auditTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.audit(now: Date())
            }
        }
    }

    func stopAudit() {
        auditTask?.cancel()
        auditTask = nil
    }

    func audit(now: Date) {
        guard let host, host.lanes.isLive, !host.lanesAreShuttingDown,
              host.engineDetectsEndOfTurn else { return }

        for source in host.lanes.openLanes {
            // Never cut a lane mid-turn. Flux finalizes after 1.8s of silence,
            // so an open turn here means the speaker is still going and closing
            // the socket would drop the tail of what they said.
            guard !host.turnIsOpen(on: source) else { continue }
            guard host.lanes.isIdle(source, at: now, preservingConversationContext: host.preservesConversationContext) else { continue }

            host.lanes.suspendToSave(source, at: now)
            let socket = host.laneSocket(for: source)
            Task { await socket.suspend() }
        }
        recycleAgedLanes(now: now)
    }

    /// Close the microphone's lane because the user muted themselves in the
    /// call. Same path as idle suspension, so the lane reopens through
    /// ``resume(_:)`` the moment the VAD hears speech after unmuting.
    func suspendMicrophoneForCallMute(now: Date) {
        guard let host, host.lanes.isLive, !host.lanesAreShuttingDown,
              host.lanes.openLanes.contains(.microphone) else { return }
        host.lanes.suspendToSave(.microphone, at: now)
        let socket = host.laneSocket(for: .microphone)
        Task { await socket.suspend() }
        AppLogger.stt.info("🔇 Microphone lane closed — muted in the call")
    }

    /// Reopen a lane's socket before the relay's 110-second limit ends it.
    ///
    /// This replaced a meeting-wide renewal that disconnected every lane on a
    /// fixed 90-second timer and reconnected them from scratch. That timer did
    /// not care whether anyone was talking: a question that straddled it lost
    /// everything said before the cut (the engine's partial turn was cleared
    /// with the socket), and the reconnect hard-coded Flux, so a Nova-3 meeting
    /// silently switched engines. It also reopened lanes that idle suspension
    /// had closed, paying for sockets nobody was speaking into.
    ///
    /// A lane is now recycled on its own clock, only while it is open, and only
    /// in a gap in speech unless the deadline is close. Recycling reuses the
    /// suspend/resume path, which keeps the engine kind and the partial turn,
    /// and the relay buffers audio while its upstream reconnects.
    private func recycleAgedLanes(now: Date) {
        guard let host else { return }
        for source in host.lanes.openLanes {
            guard let due = host.lanes.recycleAge(
                of: source, at: now, turnOpen: host.turnIsOpen(on: source)
            ) else { continue }

            AppLogger.stt.info("♻️ Recycling \(source.rawValue, privacy: .public) lane at \(Int(due.age), privacy: .public)s (midSpeech=\(due.midSpeech, privacy: .public))")
            host.lanes.suspendToRecycle(source)
            let socket = host.laneSocket(for: source)
            Task { [weak self] in
                await socket.suspend()
                self?.resume(source)
            }
        }
    }

    /// Reopen a lane because its VAD just heard speech.
    ///
    /// Called from the audio path, so it must return immediately — the socket
    /// opens on a detached task while incoming chunks accumulate in the engine's
    /// pre-roll ring and are replayed the moment it is live.
    func resume(_ source: AudioSource) {
        guard let host, !host.lanesAreShuttingDown, host.lanes.beginResume(source, at: Date()) else { return }

        Task { [weak host] in
            guard let host else { return }
            do {
                try await host.laneSocket(for: source).resume()
                host.lanes.finishResume(source, at: Date())
            } catch is CancellationError {
                // The lane was closed while the relay admitted it (the meeting
                // stopped or reconnected); whoever closed it owns what follows.
                host.lanes.cancelResume(source)
            } catch {
                // A lane that cannot reopen must not stay silently closed —
                // that would look exactly like transcription being broken.
                // Hand the whole path back to the batch engine instead.
                AppLogger.stt.error(
                    "⚡ Flux lane resume failed (\(source.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)"
                )
                host.lanes.failResume(source)
                host.abandonLanes()
            }
        }
    }
}
