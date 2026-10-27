import Foundation

/// The single place a `Error` becomes text a person reads.
///
/// `AppError` and `SupabaseError` each carry a `userFacingMessage`, but the UI
/// was reaching for `error.localizedDescription` instead — the *technical* tier,
/// written for logs. That is how "Whisper model not found: base.en. Run 'make
/// whisper-model'." and "API error (400): {...}" reached end users.
///
/// Anything that is neither of those types is deliberately not echoed: an
/// arbitrary `Error`'s description is a `URLError` code or a bridged `NSError`
/// domain, which tells a user nothing and occasionally leaks internals.
public enum ErrorPresentation {

    /// Admin/support can only act when a server returned a traceable failure or
    /// account deletion was explicitly rejected/left ambiguous by the server.
    public static func shouldContactSupport(for error: Error) -> Bool {
        if let deletion = error as? AccountDeletionError {
            return deletion.shouldContactSupport
        }
        if let supabase = error as? SupabaseError {
            switch supabase {
            case .authFailed(let detail):
                return detail.localizedCaseInsensitiveContains("user_banned")
            case .apiError(let statusCode, let detail):
                return statusCode >= 500 || detail.localizedCaseInsensitiveContains("user_banned")
            default: break
            }
        }
        return false
    }

    /// Message to show the user for any error.
    /// - Parameter fallback: copy for unrecognised errors, so each surface can
    ///   say what failed ("Couldn't save your profile.") rather than something
    ///   generic.
    public static func message(
        for error: Error,
        fallback: String = "Something went wrong. Please try again."
    ) -> String {
        if let recovery = error as? RecoveryError { return recovery.localizedDescription }
        if let deletion = error as? AccountDeletionError { return deletion.localizedDescription }
        if let appError = error as? AppError {
            return appError.userFacingMessage
        }
        if let supabaseError = error as? SupabaseError {
            return supabaseError.userFacingMessage
        }
        if error is CancellationError {
            return fallback
        }

        // `URLError` is the one Foundation error worth translating: it is what a
        // user actually hits on a train or a bad hotel network.
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "No internet connection. Check your network and try again."
            case .timedOut:
                return "The request timed out. Check your connection and try again."
            case .cannotFindHost, .dnsLookupFailed:
                return "Couldn't reach the server. Check your connection and try again."
            case .cannotConnectToHost, .badServerResponse:
                // The lookup worked, so the network is fine: the fault is ours.
                return "Meeting Flow's servers aren't responding. Your data is safe — try again in a moment."
            case .secureConnectionFailed, .serverCertificateUntrusted:
                return "Couldn't establish a secure connection. If you're on a work or public network, it may be blocking the app."
            case .cancelled:
                return fallback
            default:
                return fallback
            }
        }

        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileWriteOutOfSpaceError:
                return "Not enough storage to complete this action. Free some space, then try again."
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError, NSFileWriteVolumeReadOnlyError:
                return "Meeting Flow cannot access this file. Check the folder’s permissions and whether the drive is read-only, then try again."
            default: break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch nsError.code {
            case 28: return "Not enough storage to complete this action. Free some space, then try again."
            case 12: return RecoveryError.memory.localizedDescription
            case 13, 30: return "Meeting Flow cannot access this file. Check the folder’s permissions and whether the drive is read-only, then try again."
            default: break
            }
        }
        return fallback
    }
}
