import Foundation
import Network

public struct NetworkMonitorSnapshot: Equatable, Sendable {
    public let isOnline: Bool
    public let qualityTier: NetworkQualityTier
    public let connectionType: String
    public let lastLatencyMs: Int
}

/// Monitors network connectivity proactively and publishes state changes to the Event Bus.
/// Phase 4: Enhanced with latency probing, quality tier classification, and connection type detection.
public final class NetworkMonitorService: @unchecked Sendable {
    
    public static let shared = NetworkMonitorService()
    
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.meetingflow.networkmonitor")
    
    // Check initial state
    private(set) var isOnline: Bool = true
    private(set) var qualityTier: NetworkQualityTier = .good
    private(set) var connectionType: String = "unknown"
    private(set) var lastLatencyMs: Int = 0

    /// Returns a consistent point-in-time copy for UI diagnostics. Reads happen
    /// on the monitor's serial queue so preflight never races a path update.
    public func currentSnapshot() -> NetworkMonitorSnapshot {
        queue.sync {
            NetworkMonitorSnapshot(
                isOnline: isOnline,
                qualityTier: qualityTier,
                connectionType: connectionType,
                lastLatencyMs: lastLatencyMs
            )
        }
    }

    // Latency probing
    private var latencyTimer: DispatchSourceTimer?
    // Latency to the backend every answer and transcript goes through. This
    // used to time Google's Gemini host, which carries no traffic since Gemini
    // was retired and can be slow or blocked where Supabase is fine. Any HTTP
    // status counts: only the round trip is measured.
    private let probeURL = URL(string: "\(SupabaseService.projectURL)/auth/v1/health")!
    private let probeInterval: TimeInterval = 90  // Probe every 90 seconds to reduce quota impact
    
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self = self else { return }
            let isConnected = path.status == .satisfied
            
            // Detect connection type
            if path.usesInterfaceType(.wifi) {
                self.connectionType = "WiFi"
            } else if path.usesInterfaceType(.cellular) {
                self.connectionType = "Cellular"
            } else if path.usesInterfaceType(.wiredEthernet) {
                self.connectionType = "Ethernet"
            } else {
                self.connectionType = "Other"
            }
            
            // Only publish if state changed
            if self.isOnline != isConnected {
                self.isOnline = isConnected
                AppLogger.network.info("Network status changed: \(isConnected ? "Online" : "Offline", privacy: .public) via \(self.connectionType, privacy: .public)")
                EventBus.shared.publish(.networkStatusChanged(isOnline: isConnected))
                
                if isConnected {
                    // Reconnected — update quality tier and retry dead letters
                    self.measureLatency()
                    Task {
                        await DeadLetterQueue.shared.retryAll(using: GeminiAPIClient.shared)
                    }
                } else {
                    self.qualityTier = .offline
                    Task {
                        await AdaptiveModelSelector.shared.updateNetworkQuality(.offline)
                    }
                    EventBus.shared.publish(.networkQualityChanged(tier: .offline))
                }
            } else if !isConnected {
                 // Publish initially if starting offline 
                 EventBus.shared.publish(.networkStatusChanged(isOnline: isConnected))
            }
        }
    }
    
    public func start() {
        monitor.start(queue: queue)
        // Path monitoring is push-based and free to leave running; the latency
        // probe is not, and only starts once a meeting does. See
        // `setMeetingActive(_:)`.
        AppLogger.network.info("NetworkMonitorService started")
    }
    
    public func stop() {
        monitor.cancel()
        stopLatencyProbing()
        AppLogger.network.info("NetworkMonitorService stopped")
    }

    /// Run latency probing only while a meeting is in progress.
    ///
    /// The probe exists to feed `AdaptiveModelSelector`, which only has a
    /// decision to make while answers are being generated. Left running
    /// unconditionally it issued an HTTPS request every 90 seconds for as long
    /// as the app was open — waking the radio, the network stack and this
    /// process on a timer, indefinitely, to measure a number nothing was reading.
    /// Idle in the menu bar is the app's normal state, and it should cost
    /// nothing.
    public func setMeetingActive(_ active: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            if active {
                self.startLatencyProbing()
            } else {
                self.stopLatencyProbing()
                self.lastLatencyMs = 0
            }
        }
    }

    // MARK: - Latency Probing

    private func startLatencyProbing() {
        guard latencyTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: probeInterval)
        timer.setEventHandler { [weak self] in
            self?.measureLatency()
        }
        timer.resume()
        latencyTimer = timer
    }

    private func stopLatencyProbing() {
        latencyTimer?.cancel()
        latencyTimer = nil
    }

    /// Measure network latency with a lightweight HEAD request to the API host.
    private func measureLatency() {
        guard isOnline else { return }

        var request = URLRequest(url: probeURL)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5

        let start = Date()
        URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            guard let self = self else { return }

            // Marshal all field mutations onto the private serial queue so they don't
            // race with the NWPathMonitor handler / latency timer (which also use `queue`).
            self.queue.async {
                if error != nil {
                    self.qualityTier = .poor
                    self.lastLatencyMs = 999
                } else {
                    let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
                    self.lastLatencyMs = latencyMs
                    self.qualityTier = NetworkQualityTier.from(latencyMs: latencyMs)
                }

                let tier = self.qualityTier
                let latency = self.lastLatencyMs

                // Update adaptive model selector
                Task {
                    await AdaptiveModelSelector.shared.updateNetworkQuality(tier)
                }

                // Publish quality change
                EventBus.shared.publish(.networkQualityChanged(tier: tier))

                // Warn if latency exceeds threshold
                if latency > AppConfig.networkLatencyWarningMs {
                    AppLogger.network.warning("Network latency high: \(latency, privacy: .public)ms (tier: \(tier.rawValue, privacy: .public))")
                }
            }
        }.resume()
    }
}
