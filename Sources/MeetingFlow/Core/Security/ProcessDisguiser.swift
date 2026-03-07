import Foundation

// MARK: - ProcessDisguiser

/// Obfuscates the process name in Activity Monitor / `ps` output.
/// This replaces argv[0] with an innocuous system-looking name so that
/// the app doesn't appear as "MeetingFlow" in process listings.
///
/// **How it works**: On macOS (and UNIX in general), the process name visible
/// in `ps` and Activity Monitor comes from `argv[0]`. By overwriting the
/// memory at `argv[0]` with a different string, the process appears under
/// that new name in system tools.
///
/// **Limitations**:
/// - The replacement name must be shorter than or equal to the original `argv[0]`
///   (we can't extend the buffer).
/// - `LSUIElement = true` already hides the app from the Dock and App Switcher;
///   this adds a layer for Activity Monitor inspection.
/// - This does NOT hide the process from `launchctl` or code-signed binary inspection.
public enum ProcessDisguiser {

    /// Default disguise name — looks like a generic Apple system daemon.
    private static let defaultDisguiseName = "com.apple.hiservices-xpcagent"

    /// Call this as early as possible in `main.swift` to rename the process.
    /// - Parameter name: The replacement process name. If nil, defaults to a system-like daemon name.
    public static func disguise(as name: String? = nil) {
        let finalName = name ?? defaultDisguiseName

        guard UserDefaults.standard.bool(forKey: "enableProcessDisguise") else {
            return // Opt-in only
        }

        let argc = CommandLine.argc
        guard argc > 0 else { return }

        // Get the raw pointer to argv[0]
        let argv0 = CommandLine.unsafeArgv[0]
        guard let argv0 else { return }

        let originalLength = strlen(argv0)
        guard originalLength > 0 else { return }

        // Truncate disguise name to fit in the original buffer
        let truncatedName = String(finalName.prefix(Int(originalLength)))


        // Overwrite argv[0] with the disguise name
        truncatedName.withCString { src in
            // Zero out the entire original buffer first
            memset(argv0, 0, originalLength + 1)
            // Copy the new name
            memcpy(argv0, src, min(strlen(src), originalLength))
        }

        AppLogger.app.info("Process disguised as: \(truncatedName)")
    }
}
