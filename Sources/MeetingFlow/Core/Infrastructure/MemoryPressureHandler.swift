import Foundation

// MARK: - Memory Pressure Level

/// Abstracted memory pressure level for event bus.
public enum MemoryPressureLevel: String, Sendable {
    case normal
    case warning
    case critical
}

// MARK: - MemoryPressureHandler

/// Responds to macOS memory pressure notifications to protect system stability.
/// - `.warning` → trim response cache to 128MB, pause prefetching
/// - `.critical` → clear cache entirely, unload Whisper model
///
/// Thread safety: All mutable state (`isHandlingPressure`, `currentLevel`) is
/// protected by `cleanupQueue` (serial). The GCD memory pressure source dispatches
/// on `.global(qos: .utility)`, but state mutations always go through `cleanupQueue`.
public final class MemoryPressureHandler: @unchecked Sendable {

    // MARK: - Singleton

    public static let shared = MemoryPressureHandler()

    // MARK: - State

    private var source: DispatchSourceMemoryPressure?
    private let cleanupQueue = DispatchQueue(label: "com.meetingflow.memorypressure.cleanup")
    private var isHandlingPressure = false
    /// Identifies the cleanup currently allowed to clear `isHandlingPressure`.
    /// A critical event is allowed to supersede warning cleanup without the old
    /// task incorrectly reopening the gate while the critical work continues.
    private var cleanupGeneration = 0
    private var _currentLevel: MemoryPressureLevel = .normal

    /// Current memory pressure level (thread-safe read).
    public var currentLevel: MemoryPressureLevel {
        cleanupQueue.sync { _currentLevel }
    }

    // MARK: - Init

    private init() {}

    // MARK: - Lifecycle

    /// Start monitoring memory pressure events from the kernel.
    public func start() {
        // `.normal` is subscribed as well as `.warning`/`.critical`: without it
        // the kernel's "pressure has passed" edge is never delivered,
        // `_currentLevel` stays pinned at whatever it last escalated to for the
        // rest of the process, and anything reading `currentLevel` to decide
        // whether it may allocate stays in degraded mode indefinitely.
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: .global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = source.data

            if event.contains(.critical) {
                self.handleCritical()
            } else if event.contains(.warning) {
                self.handleWarning()
            } else if event.contains(.normal) {
                self.handleNormal()
            }
        }

        source.resume()
        self.source = source
        AppLogger.app.info("MemoryPressureHandler started")
    }

    /// Stop monitoring.
    public func stop() {
        source?.cancel()
        source = nil
        cleanupQueue.sync { _currentLevel = .normal }
        AppLogger.app.info("MemoryPressureHandler stopped")
    }

    // MARK: - Handlers

    private func handleWarning() {
        guard let generation = beginHandlingPressure(level: .warning) else { return }
        AppLogger.app.warning("Memory pressure: WARNING — trimming cache")

        EventBus.shared.publish(.memoryPressureChanged(level: .warning))

        // Trim response cache to reduced budget
        Task.detached(priority: .utility) {
            await ResponseCache.shared.trimToSize(AppConfig.reducedMemoryBudgetBytes)
            self.endHandlingPressure(generation: generation)
        }
    }

    private func handleCritical() {
        guard let generation = beginHandlingPressure(level: .critical) else { return }
        AppLogger.app.error("Memory pressure: CRITICAL — clearing cache and unloading model")

        EventBus.shared.publish(.memoryPressureChanged(level: .critical))

        // Aggressive: clear everything non-essential
        Task.detached(priority: .high) {
            await ResponseCache.shared.clearAll()
            await WhisperEngine.shared.unload()
            self.endHandlingPressure(generation: generation)
        }
    }

    /// Pressure has subsided. Publishes the transition so subscribers can lift
    /// whatever restraint they applied, and returns `currentLevel` to `.normal`.
    private func handleNormal() {
        let wasElevated = cleanupQueue.sync { () -> Bool in
            guard _currentLevel != .normal else { return false }
            _currentLevel = .normal
            return true
        }
        guard wasElevated else { return }

        AppLogger.app.info("Memory pressure: back to NORMAL")
        EventBus.shared.publish(.memoryPressureChanged(level: .normal))
    }

    /// Claim the cleanup slot, or decline if one is already running.
    ///
    /// `.critical` is allowed to pre-empt an in-progress `.warning`. The kernel
    /// escalates warning → critical precisely when trimming was not enough, and
    /// the plain "already handling" guard dropped that second notification —
    /// so the response to running out of memory was whatever the warning had
    /// already decided to do, and the Whisper model was never released. A
    /// critical pass is never itself pre-empted.
    private func beginHandlingPressure(level: MemoryPressureLevel) -> Int? {
        cleanupQueue.sync {
            if isHandlingPressure {
                guard level == .critical, _currentLevel != .critical else {
                    AppLogger.app.debug("Memory pressure cleanup already in progress")
                    return nil
                }
                AppLogger.app.warning("Memory pressure escalated to CRITICAL mid-cleanup — pre-empting")
            }
            isHandlingPressure = true
            _currentLevel = level
            cleanupGeneration &+= 1
            return cleanupGeneration
        }
    }

    private func endHandlingPressure(generation: Int) {
        cleanupQueue.async {
            guard self.cleanupGeneration == generation else { return }
            self.isHandlingPressure = false
        }
    }
}
