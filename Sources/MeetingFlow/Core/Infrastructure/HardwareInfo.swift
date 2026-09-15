import Foundation

// MARK: - HardwareInfo

/// Detects hardware capabilities (chip family, Neural Engine availability, RAM)
/// to enable chip-aware model selection and compute optimization.
public struct HardwareInfo: Sendable {

    // MARK: - Chip Family

    /// Known Apple Silicon and Intel families for model routing.
    public enum ChipFamily: String, Sendable {
        case appleM1        = "Apple M1"
        case appleM2        = "Apple M2"
        case appleM3        = "Apple M3"
        case appleM4        = "Apple M4"
        case intelCore      = "Intel"
        case unknown        = "Unknown"
    }

    // MARK: - Compute Tier

    /// Abstracted compute capability tier for downstream decision making.
    public enum ComputeTier: Int, Comparable, Sendable {
        case low    = 0   // Intel or very old hardware
        case medium = 1   // M1 base
        case high   = 2   // M2/M3/M4 or M1 Pro+

        public static func < (lhs: ComputeTier, rhs: ComputeTier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    // MARK: - Properties

    public let chipFamily: ChipFamily
    public let isAppleSilicon: Bool
    public let hasNeuralEngine: Bool
    public let physicalMemoryGB: Int
    public let processorCount: Int
    public let thermalState: ProcessInfo.ThermalState
    public let isLowPowerMode: Bool
    public let computeTier: ComputeTier

    // MARK: - Singleton (snapshot at first access)

    public static let current = HardwareInfo()

    // MARK: - Init

    private init() {
        let cpuBrand = Self.sysctlString("machdep.cpu.brand_string")
        let isARM = Self.sysctlString("hw.machine").hasPrefix("arm64") ||
                     Self.sysctlInt("hw.optional.arm64") == 1

        self.isAppleSilicon = isARM
        self.hasNeuralEngine = isARM  // All Apple Silicon Macs have ANE
        self.physicalMemoryGB = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024))
        self.processorCount = ProcessInfo.processInfo.processorCount
        self.thermalState = ProcessInfo.processInfo.thermalState
        self.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

        // Detect chip family from CPU brand string
        if isARM {
            if cpuBrand.contains("M4") {
                self.chipFamily = .appleM4
            } else if cpuBrand.contains("M3") {
                self.chipFamily = .appleM3
            } else if cpuBrand.contains("M2") {
                self.chipFamily = .appleM2
            } else {
                self.chipFamily = .appleM1
            }
        } else {
            self.chipFamily = cpuBrand.contains("Intel") ? .intelCore : .unknown
        }

        // Derive compute tier
        switch self.chipFamily {
        case .appleM3, .appleM4:
            self.computeTier = .high
        case .appleM2:
            self.computeTier = processorCount >= 10 ? .high : .medium // Pro/Max vs base
        case .appleM1:
            self.computeTier = processorCount >= 10 ? .high : .medium
        case .intelCore, .unknown:
            self.computeTier = .low
        }
        let family = self.chipFamily.rawValue
        let ane = self.hasNeuralEngine
        let ram = self.physicalMemoryGB
        let cores = self.processorCount
        let tier = String(describing: self.computeTier)
        
        AppLogger.app.info("HardwareInfo: \(family, privacy: .public) | ANE=\(ane, privacy: .public) | RAM=\(ram, privacy: .public)GB | cores=\(cores, privacy: .public) | tier=\(tier, privacy: .public)")
    }

    // MARK: - Recommended Models

    /// Recommended Whisper model based on device capability.
    public var recommendedWhisperModel: WhisperModelSize {
        switch computeTier {
        case .high:
            return .small       // High-accuracy, fast enough on M2+/M1 Pro
        case .medium:
            return .base        // Good balance on M1 base
        case .low:
            return .tinyEn      // Minimal footprint on Intel
        }
    }

    /// Whether the device can comfortably run background prefetching.
    public var canPrefetch: Bool {
        computeTier >= .medium && physicalMemoryGB >= 8
    }

    // MARK: - Sysctl Helpers

    private static func sysctlString(_ name: String) -> String {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &buffer, &size, nil, 0)
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func sysctlInt(_ name: String) -> Int {
        var value: Int = 0
        var size = MemoryLayout<Int>.size
        sysctlbyname(name, &value, &size, nil, 0)
        return value
    }
}
