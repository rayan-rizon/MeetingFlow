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
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = source.data

            if event.contains(.critical) {
                self.handleCritical()
            } else if event.contains(.warning) {
                self.handleWarning()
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
        AppLogger.app.info("MemoryPressureHandler stopped")
    }

    // MARK: - Handlers

    private func handleWarning() {
        guard beginHandlingPressure(level: .warning) else { return }
        AppLogger.app.warning("Memory pressure: WARNING — trimming cache")

        EventBus.shared.publish(.memoryPressureChanged(level: .warning))

        // Trim response cache to reduced budget
        Task.detached(priority: .utility) {
            await ResponseCache.shared.trimToSize(AppConfig.reducedMemoryBudgetBytes)
            self.endHandlingPressure()
        }
    }

    private func handleCritical() {
        guard beginHandlingPressure(level: .critical) else { return }
        AppLogger.app.error("Memory pressure: CRITICAL — clearing cache and unloading model")

        EventBus.shared.publish(.memoryPressureChanged(level: .critical))

        // Aggressive: clear everything non-essential
        Task.detached(priority: .high) {
            await ResponseCache.shared.clearAll()
            await WhisperEngine.shared.unload()
            self.endHandlingPressure()
        }
    }

    private func beginHandlingPressure(level: MemoryPressureLevel) -> Bool {
        cleanupQueue.sync {
            guard !isHandlingPressure else {
                AppLogger.app.debug("Memory pressure cleanup already in progress")
                return false
            }
            isHandlingPressure = true
            _currentLevel = level
            return true
        }
    }

    private func endHandlingPressure() {
        cleanupQueue.async {
            self.isHandlingPressure = false
        }
    }
}
