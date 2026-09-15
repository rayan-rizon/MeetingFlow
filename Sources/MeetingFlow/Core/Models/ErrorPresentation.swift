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

    /// Message to show the user for any error.
    /// - Parameter fallback: copy for unrecognised errors, so each surface can
    ///   say what failed ("Couldn't save your profile.") rather than something
    ///   generic.
    public static func message(
        for error: Error,
        fallback: String = "Something went wrong. Please try again."
    ) -> String {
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
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Couldn't reach the server. Check your connection and try again."
            case .secureConnectionFailed, .serverCertificateUntrusted:
                return "Couldn't establish a secure connection. If you're on a work or public network, it may be blocking the app."
            case .cancelled:
                return fallback
            default:
                return fallback
            }
        }

        return fallback
    }
}
