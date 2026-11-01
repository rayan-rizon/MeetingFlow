import Foundation

/// One authenticated call to a Supabase Edge Function: which function, what to
/// send it, and any extra headers.
struct EdgeFunctionCall {
    let name: String
    /// A POST with this as its JSON body; without one the call is a GET.
    let body: [String: Any]?
    /// Added after the defaults, so a caller can override one.
    let headers: [String: String]

    /// The request, signed with the user's token and the project key.
    func request(token: String) throws -> URLRequest {
        guard let url = URL(string: "\(SupabaseService.projectURL)/functions/v1/\(name)") else {
            throw SupabaseError.invalidURL
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        if let body {
            // `JSONSerialization` raises an Objective-C exception, not a Swift
            // error, for a value that is not JSON (a Date, say), which would end the app.
            guard JSONSerialization.isValidJSONObject(body) else {
                throw SupabaseError.networkError("The request body is not valid JSON.")
            }
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else {
            request.httpMethod = "GET"
        }
        return request
    }
}

extension HTTPURLResponse {
    /// The server did not accept the token: worth one refresh and one more try.
    var isAuthRejection: Bool { [401, 403].contains(statusCode) }
}
