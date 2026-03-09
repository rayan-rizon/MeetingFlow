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
public final class MemoryPressureHandler: @unchecked Sendable {

    // MARK: - Singleton

    public static let shared = MemoryPressureHandler()

    // MARK: - State

    private var source: DispatchSourceMemoryPressure?
    private let cleanupQueue = DispatchQueue(label: "com.meetingflow.memorypressure.cleanup")
    private var isHandlingPressure = false
    public private(set) var currentLevel: MemoryPressureLevel = .normal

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
        guard beginHandlingPressure() else { return }
        currentLevel = .warning
        AppLogger.app.warning("Memory pressure: WARNING — trimming cache")

        EventBus.shared.publish(.memoryPressureChanged(level: .warning))

        // Trim response cache to reduced budget
        Task.detached(priority: .utility) {
            await ResponseCache.shared.trimToSize(AppConfig.reducedMemoryBudgetBytes)
            self.endHandlingPressure()
        }
    }

    private func handleCritical() {
        guard beginHandlingPressure() else { return }
        currentLevel = .critical
        AppLogger.app.error("Memory pressure: CRITICAL — clearing cache and unloading model")

        EventBus.shared.publish(.memoryPressureChanged(level: .critical))

        // Aggressive: clear everything non-essential
        Task.detached(priority: .high) {
            await ResponseCache.shared.clearAll()
            await WhisperEngine.shared.unload()
            self.endHandlingPressure()
        }
    }

    private func beginHandlingPressure() -> Bool {
        cleanupQueue.sync {
            guard !isHandlingPressure else {
                AppLogger.app.debug("Memory pressure cleanup already in progress")
                return false
            }
            isHandlingPressure = true
            return true
        }
    }

    private func endHandlingPressure() {
        cleanupQueue.async {
            self.isHandlingPressure = false
        }
    }
}
