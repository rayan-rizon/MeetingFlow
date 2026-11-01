import Foundation

/// What comes back from a social sign-in.
///
/// Only a one-use authorization code, redeemed with the verifier of the attempt
/// that started it, may install a session. Callbacks that carry tokens directly
/// (the old implicit flow), that come from somewhere else, or that say the same
/// thing twice are refused.
enum OAuthCallback {
    private static let expected: [String?] = ["meetingflow", "auth", "/callback"]

    /// The code in a sign-in callback, or why the callback was refused.
    static func authorizationCode(from url: URL) throws -> String {
        guard [url.scheme, url.host, url.path] == expected else {
            throw SupabaseError.authFailed("Unexpected sign-in callback")
        }

        let params = try parameters(of: url)
        if let error = params["error"] {
            let description = params["error_description"] ?? ""
            throw SupabaseError.authFailed(description.isEmpty ? error : description)
        }
        guard params["access_token"] == nil, params["refresh_token"] == nil else {
            throw SupabaseError.authFailed("Sign-in callback carried tokens instead of a code")
        }
        guard let code = params["code"], !code.isEmpty else {
            throw SupabaseError.authFailed("Sign-in callback is missing an authorization code")
        }
        return code
    }

    /// The parameters from the query and the fragment together. A name that
    /// appears twice, in either place, is ambiguous and refused.
    private static func parameters(of url: URL) throws -> [String: String] {
        var params: [String: String] = [:]
        for part in [url.query, url.fragment].compactMap({ $0 }) {
            for item in URLComponents(string: "?" + part)?.queryItems ?? [] {
                guard params[item.name] == nil else {
                    throw SupabaseError.authFailed("Ambiguous sign-in callback")
                }
                params[item.name] = item.value ?? ""
            }
        }
        return params
    }
}
