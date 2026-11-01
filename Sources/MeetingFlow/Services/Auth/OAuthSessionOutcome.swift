#if canImport(AuthenticationServices) && os(macOS)
import AuthenticationServices
import Foundation

/// What the system's sign-in sheet reported back, as the sign-in flow reads it:
/// the callback address to check, or the reason there is none.
enum OAuthSessionOutcome {
    static func result(callbackURL: URL?, error: Error?) -> Result<URL, Error> {
        if let error {
            // Closing the sheet is the person changing their mind, not a fault.
            let closed = (error as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue
            return .failure(closed ? SupabaseError.authFailed("Sign-in cancelled") : error)
        }
        guard let callbackURL else {
            return .failure(SupabaseError.authFailed("No callback URL"))
        }
        return .success(callbackURL)
    }
}
#endif
