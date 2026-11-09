import Foundation
import ObjCExceptionCatcher

/// An Objective-C exception turned into a Swift error.
struct ObjCExceptionError: LocalizedError {
    let name: String
    let reason: String
    var errorDescription: String? { "\(name): \(reason)" }
}

enum ObjCException {
    /// Runs `body`; an Objective-C exception it raises is thrown as a Swift error.
    static func catching(_ body: () -> Void) throws {
        var error: NSError?
        let succeeded = MFCatchObjCException({ body() }, &error)
        guard succeeded else {
            let info = error?.userInfo ?? [:]
            throw ObjCExceptionError(name: info["ExceptionName"] as? String ?? "NSException",
                                     reason: info["ExceptionReason"] as? String ?? error?.localizedDescription ?? "unknown")
        }
    }
}

/// AVAudioEngine reports an unusable input (no microphone, or an invalid hardware
/// format) by raising an Objective-C exception from `installTap` and `start`.
/// Every such call goes through here so that becomes `audioInputUnavailable`, an
/// ordinary "no microphone" state, instead of ending the app.
enum SafeAudioEngine {
    @discardableResult
    static func perform<T>(_ body: () throws -> T) throws -> T {
        var result: T?
        var swiftError: Error?
        do {
            try ObjCException.catching {
                do { result = try body() } catch { swiftError = error }
            }
        } catch {
            AppLogger.audio.error("Audio engine raised: \(error.localizedDescription, privacy: .public)")
            throw AppError.audioInputUnavailable
        }
        if let swiftError { throw swiftError }
        guard let result else { throw AppError.audioInputUnavailable }
        return result
    }
}
