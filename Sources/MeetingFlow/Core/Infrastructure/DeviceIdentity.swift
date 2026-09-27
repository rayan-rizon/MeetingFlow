import Foundation
#if os(macOS)
import IOKit
#endif

/// Identifies this Mac to the AI endpoints, which admit one Free account per
/// device each month (`admit_free_usage`). Paid plans are unaffected.
///
/// The hardware UUID survives reinstalls and new accounts; only its hash is
/// stored server-side. When it cannot be read, a UUID persisted in defaults
/// stands in, so the device keeps one identity rather than a new one per launch.
enum DeviceIdentity {
    static let headerName = "x-device-id"

    static let identifier: String = {
        #if os(macOS)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        if let uuid = IORegistryEntryCreateCFProperty(
            service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? String, !uuid.isEmpty {
            return uuid
        }
        #endif
        let key = "deviceIdentityFallback"
        if let stored = UserDefaults.standard.string(forKey: key), !stored.isEmpty {
            return stored
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: key)
        return generated
    }()
}

extension URLRequest {
    /// Attach the device identity the AI endpoints use for Free-tier admission.
    mutating func setDeviceIdentity() {
        setValue(DeviceIdentity.identifier, forHTTPHeaderField: DeviceIdentity.headerName)
    }
}
