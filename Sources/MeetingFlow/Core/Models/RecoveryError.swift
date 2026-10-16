import Foundation

/// Only explicitly authored copy crosses the UI boundary. Diagnostic details stay in logs.
public enum RecoveryError: LocalizedError, Sendable {
    case storage(requiredBytes: Int64)
    case memory
    case unsupportedModel
    case invalidModel
    case modelUnavailable

    public var errorDescription: String? {
        switch self {
        case .storage(let bytes):
            return "Not enough storage for this offline model. Free about \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)), then retry in Audio & Models, or choose another transcription option."
        case .memory:
            return "Offline transcription paused because memory is low. Close other apps, then retry in Audio & Models, or choose another transcription option."
        case .unsupportedModel:
            return "This offline model cannot run on this device. Choose a smaller model that supports your language, or select cloud transcription in Audio & Models (internet and credits required)."
        case .invalidModel:
            return "The offline model could not be opened. Retry setup in Audio & Models. If it still fails, choose another transcription option."
        case .modelUnavailable:
            return "Offline transcription is unavailable. Open Audio & Models to retry setup or choose another transcription option."
        }
    }
}

public enum OfflineModelPhase: String, Sendable {
    case idle, downloading, loading, ready, failed, paused, cancelled
}

/// Conservative working-space budgets include compilation/temporary files; not download sizes.
public enum OfflineModelResources {
    static func cachedFolders(in destination: URL, variant: String) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return entries.filter { folder in
            let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true &&
                (folder.lastPathComponent == variant || folder.lastPathComponent.hasSuffix("_" + variant) || folder.lastPathComponent.hasSuffix("-" + variant))
        }
    }

    static func cachedBytes(in destination: URL, variant: String) -> Int64 {
        let fm = FileManager.default
        var cached: Int64 = 0
        for folder in cachedFolders(in: destination, variant: variant) {
            if let files = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
                for case let file as URL in files {
                    if let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true { cached += Int64(values.fileSize ?? 0) }
                }
            }
        }
        return cached
    }

    public static func diskBudget(for model: WhisperModelSize) -> Int64 {
        switch model {
        case .tinyEn: return 600_000_000
        case .baseEn, .base: return 1_000_000_000
        case .small, .distilSmallEn: return 2_000_000_000
        case .distilLargeV3: return 4_000_000_000
        }
    }

    public static func validate(model: WhisperModelSize, physicalMemory: UInt64, criticalPressure: Bool, freeBytes: Int64, cachedBytes: Int64 = 0) throws {
        if criticalPressure { throw RecoveryError.memory }
        // Admission floors protect the process; model initialization remains the final capability check.
        let minimumRAM: UInt64 = model == .distilLargeV3 ? 8_000_000_000 : (model == .tinyEn ? 2_000_000_000 : 4_000_000_000)
        if physicalMemory < minimumRAM { throw RecoveryError.unsupportedModel }
        let required = max(128_000_000, diskBudget(for: model) - max(0, cachedBytes))
        if freeBytes < required { throw RecoveryError.storage(requiredBytes: required) }
    }
}
