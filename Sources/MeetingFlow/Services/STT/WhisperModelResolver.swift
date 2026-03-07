import Foundation

// MARK: - WhisperModelResolver

enum WhisperModelResolver {
    static let preferenceKey = "selectedWhisper"

    static func resolvedModel(userDefaults: UserDefaults = .standard) -> WhisperModelSize {
        if let raw = userDefaults.string(forKey: preferenceKey),
           let model = WhisperModelSize(rawValue: raw) {
            return model
        }

        return HardwareInfo.current.recommendedWhisperModel
    }
}
