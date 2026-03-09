import Foundation

enum LocalDataScope {
    static let signedOutScope = "signed_out"

    static func scopeID(for userID: String?) -> String {
        guard let userID else { return signedOutScope }
        let trimmed = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return signedOutScope }

        let sanitized = trimmed.unicodeScalars.map { scalar -> Character in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", "-", "_":
                return Character(scalar)
            default:
                return "_"
            }
        }

        let value = String(sanitized)
        return value.isEmpty ? signedOutScope : value
    }

    static func appRootDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent(AppConfig.bundleIdentifier, isDirectory: true)
    }

    static func accountsDirectory() -> URL {
        appRootDirectory().appendingPathComponent("accounts", isDirectory: true)
    }

    static func scopedDirectory(for userID: String?) -> URL {
        scopedDirectory(scopeID: scopeID(for: userID))
    }

    static func scopedDirectory(scopeID: String) -> URL {
        accountsDirectory().appendingPathComponent(scopeID, isDirectory: true)
    }

    static func legacySessionFileURL() -> URL {
        appRootDirectory().appendingPathComponent("sessions.json")
    }

    static func legacyCacheDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeetingFlow/cache", isDirectory: true)
    }
}
