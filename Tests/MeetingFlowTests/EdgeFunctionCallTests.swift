import XCTest
@testable import MeetingFlow

/// The request behind every authenticated call to a Supabase Edge Function, and
/// when a reply means "refresh the token and try once more".
final class EdgeFunctionCallTests: XCTestCase {

    private func request(
        _ name: String = "ai-proxy",
        body: [String: Any]? = nil,
        headers: [String: String] = [:],
        token: String = "tok-123"
    ) throws -> URLRequest {
        try EdgeFunctionCall(name: name, body: body, headers: headers).request(token: token)
    }

    // MARK: What is asked for

    func testTheCallGoesToTheFunctionsEndpointOfTheProject() throws {
        let url = try XCTUnwrap(request("flux-relay").url)

        XCTAssertEqual(url.absoluteString, "\(SupabaseService.projectURL)/functions/v1/flux-relay")
    }

    func testWithoutABodyItIsAGet() throws {
        let get = try request()

        XCTAssertEqual(get.httpMethod, "GET")
        XCTAssertNil(get.httpBody)
    }

    func testWithABodyItIsAPostCarryingThatBodyAsJSON() throws {
        let post = try request(body: ["model": "luna", "turns": 3])

        XCTAssertEqual(post.httpMethod, "POST")
        let sent = try XCTUnwrap(post.httpBody)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        XCTAssertEqual(decoded["model"] as? String, "luna")
        XCTAssertEqual(decoded["turns"] as? Int, 3)
    }

    func testAnEmptyBodyIsStillAPost() throws {
        let post = try request(body: [:])

        XCTAssertEqual(post.httpMethod, "POST")
        XCTAssertEqual(post.httpBody, Data("{}".utf8))
    }

    /// `JSONSerialization` raises an Objective-C exception for a value that is
    /// not JSON, which would end the app; the call reports an error instead.
    func testABodyThatCannotBeSentIsAnErrorNotACrash() {
        XCTAssertThrowsError(try request(body: ["when": Date()]), "a Date is not JSON")
        XCTAssertThrowsError(try request(body: ["nested": ["bad": Date()]]))
    }

    // MARK: Who is asking

    func testTheRequestCarriesTheProjectKeyAndTheUsersToken() throws {
        let sent = try request(token: "tok-abc")

        XCTAssertEqual(sent.value(forHTTPHeaderField: "Authorization"), "Bearer tok-abc")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "apikey"), SupabaseService.getAnonKey())
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testTheCallersHeadersAreAddedAfterTheDefaults() throws {
        let sent = try request(headers: ["x-capability": "meeting_insights", "Content-Type": "text/plain"])

        XCTAssertEqual(sent.value(forHTTPHeaderField: "x-capability"), "meeting_insights")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Content-Type"), "text/plain", "the caller can override a default")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123", "the rest are kept")
    }

    // MARK: When to refresh

    private func response(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    func testOnlyAnUnauthorisedOrForbiddenReplyAsksForANewToken() {
        XCTAssertTrue(response(401).isAuthRejection)
        XCTAssertTrue(response(403).isAuthRejection)
        for status in [200, 204, 400, 402, 404, 429, 500, 502] {
            XCTAssertFalse(response(status).isAuthRejection, "\(status)")
        }
    }
}
