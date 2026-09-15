import XCTest
@testable import MeetingFlow

/// The UI reached for `error.localizedDescription` — the technical tier written
/// for logs — so developer text reached end users. Everything user-visible now
/// goes through `ErrorPresentation`, and these pin what it is allowed to emit.
final class ErrorPresentationTests: XCTestCase {

    /// Strings that should never appear in front of a user, each of which was
    /// reachable before this layer existed.
    private let forbidden = [
        "make whisper-model",  // a Makefile target
        "OSStatus",            // a raw Carbon status
        "API error (",         // raw status interpolation
        "HARM_CATEGORY",       // a raw provider enum
        "NSError", "Error Domain", "Optional(",
        "{", "}",              // raw JSON payloads
    ]

    private func assertClean(_ message: String, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(message.isEmpty, "\(label) produced an empty message", file: file, line: line)
        for token in forbidden {
            XCTAssertFalse(
                message.contains(token),
                "\(label) leaked '\(token)': \(message)",
                file: file, line: line
            )
        }
    }

    // MARK: - AppError and SupabaseError route to their user-facing tier

    func testAppErrorsUseTheirUserFacingMessage() {
        let error = AppError.modelNotFound(name: "base.en")
        XCTAssertEqual(ErrorPresentation.message(for: error), error.userFacingMessage)
        assertClean(ErrorPresentation.message(for: error), "modelNotFound")
    }

    func testSupabaseApiErrorsNeverEchoTheRawPayload() {
        // This is exactly what reached the sign-in form before.
        let raw = SupabaseError.apiError(
            statusCode: 400,
            message: #"{"error":"invalid_grant","error_description":"Invalid login credentials"}"#
        )
        let message = ErrorPresentation.message(for: raw)
        assertClean(message, "apiError")
        XCTAssertTrue(
            message.lowercased().contains("don't match"),
            "a bad password should say so plainly: \(message)"
        )
    }

    func testCommonAuthFailuresGetActionableCopy() {
        let cases: [(String, String)] = [
            ("Invalid login credentials", "don't match"),
            ("Email not confirmed", "confirm your email"),
            ("User already registered", "already exists"),
            ("Password should be at least 6 characters", "longer password"),
            ("For security purposes, you can only request this after 47 seconds", "too many attempts"),
        ]
        for (raw, expected) in cases {
            let message = SupabaseError.friendlyAuthMessage(raw)
            XCTAssertTrue(
                message.lowercased().contains(expected),
                "'\(raw)' should map to copy containing '\(expected)', got: \(message)"
            )
            assertClean(message, raw)
        }
    }

    func testUnrecognisedAuthTextIsNotEchoedVerbatim() {
        let raw = "pgrst_internal_500 {\"hint\":null,\"details\":\"stack trace here\"}"
        let message = SupabaseError.friendlyAuthMessage(raw)
        assertClean(message, "unrecognised auth error")
        XCTAssertFalse(message.contains("stack trace"))
        XCTAssertFalse(message.contains("pgrst"))
    }

    // MARK: - Foundation errors

    func testOfflineIsReportedAsOfflineNotAsAnErrorCode() {
        let message = ErrorPresentation.message(for: URLError(.notConnectedToInternet))
        XCTAssertTrue(message.lowercased().contains("internet"), message)
        assertClean(message, "URLError.notConnectedToInternet")
    }

    func testUnknownErrorsUseTheCallerSFallbackRatherThanTheirOwnDescription() {
        struct Internal: Error { let detail = "table_xyz constraint violation" }
        let message = ErrorPresentation.message(
            for: Internal(),
            fallback: "Couldn't save your profile. Try again."
        )
        XCTAssertEqual(message, "Couldn't save your profile. Try again.")
        XCTAssertFalse(message.contains("constraint"))
    }

    func testEveryFallbackPathStillProducesSomethingToRead() {
        let errors: [Error] = [
            URLError(.timedOut),
            URLError(.secureConnectionFailed),
            URLError(.badServerResponse),
            CancellationError(),
            NSError(domain: "SQLite", code: 11),
            SupabaseError.networkError("nw_connection failed"),
            SupabaseError.noRefreshToken,
            AppError.keychainAccessFailed(status: -25300),
        ]
        for error in errors {
            assertClean(ErrorPresentation.message(for: error), "\(error)")
        }
    }
}
