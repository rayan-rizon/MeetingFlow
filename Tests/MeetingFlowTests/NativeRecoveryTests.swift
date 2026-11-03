import Foundation
import XCTest
@testable import MeetingFlow

final class NativeRecoveryTests: XCTestCase {
    func testAccountDeletionReauthenticationRefusalIsActionable() {
        let error = AccountDeletionError(statusCode: 403, body: Data("{\"code\":\"PT403\",\"message\":\"recent authentication required\"}".utf8))
        XCTAssertTrue(error.localizedDescription.contains("Sign in again"))
        XCTAssertFalse(error.shouldContactSupport)
    }
    func testOfflineRecoveryMessagesOnlyOfferSelfServiceActions() {
        let errors: [RecoveryError] = [.storage(requiredBytes: 1_000_000_000), .memory, .unsupportedModel, .invalidModel, .modelUnavailable]
        for error in errors {
            let message = error.localizedDescription.lowercased()
            XCTAssertFalse(message.contains("contact support"), message)
            XCTAssertTrue(message.contains("audio & models"), message)
        }
    }
    func testStorageAndPermissionsExplainRecoveryWithoutDiagnostics() {
        for code in [NSFileWriteOutOfSpaceError, NSFileWriteNoPermissionError, NSFileReadNoPermissionError, NSFileWriteVolumeReadOnlyError] {
            let message = ErrorPresentation.message(for: NSError(domain: NSCocoaErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: "secret table /private/path"]))
            XCTAssertTrue(message.contains("storage") || message.contains("permission"), message)
            XCTAssertFalse(message.contains("secret"))
            XCTAssertTrue(message.contains("try again"))
        }
    }
    func testResourceBudgetsCoverEverySelectableModel() throws {
        for model in WhisperModelSize.allCases {
            let budget = OfflineModelResources.diskBudget(for: model)
            XCTAssertGreaterThan(budget, 128_000_000)
            XCTAssertThrowsError(try OfflineModelResources.validate(model: model, physicalMemory: 32_000_000_000, criticalPressure: false, freeBytes: budget - 1))
            try OfflineModelResources.validate(model: model, physicalMemory: 32_000_000_000, criticalPressure: false, freeBytes: budget)
            try OfflineModelResources.validate(model: model, physicalMemory: 32_000_000_000, criticalPressure: false, freeBytes: 128_000_000, cachedBytes: budget)
        }
    }
    func testCacheRepairTargetsOnlySelectedModelAndSkipsSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("openai_whisper-base")
        let english = root.appendingPathComponent("openai_whisper-base.en")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: english, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 32).write(to: base.appendingPathComponent("weights.bin"))
        try Data(repeating: 2, count: 64).write(to: english.appendingPathComponent("weights.bin"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias_base"), withDestinationURL: english)
        XCTAssertEqual(OfflineModelResources.cachedFolders(in: root, variant: "base").map(\.lastPathComponent), ["openai_whisper-base"])
        XCTAssertEqual(OfflineModelResources.cachedBytes(in: root, variant: "base"), 32)
        XCTAssertEqual(OfflineModelResources.cachedBytes(in: root, variant: "base.en"), 64)
    }
    func testLowMemoryAndPressureBlockReloadEvenWithCachedModel() {
        for pressure in [false, true] {
            XCTAssertThrowsError(try OfflineModelResources.validate(model: .distilLargeV3, physicalMemory: pressure ? 32_000_000_000 : 4_000_000_000, criticalPressure: pressure, freeBytes: Int64.max, cachedBytes: Int64.max))
        }
    }
    func testUnavailablePreflightNeverClaimsLoadingUnlessActuallyLoading() {
        func detail(loading: Bool, failure: String? = nil) -> String {
            let inputs = InterviewPreflightInputs(microphone: .authorized, systemAudioEnabled: false, screenRecordingGranted: false, transcriptionEngine: .whisper, transcriptionReady: false, transcriptionDetail: failure, transcriptionLoading: loading, networkOnline: true, aiReady: true, screenContextAvailable: false)
            return InterviewPreflightEngine.snapshot(for: inputs).checks.first { $0.id == "transcription" }!.detail
        }
        XCTAssertFalse(detail(loading: false).contains("loading"))
        XCTAssertTrue(detail(loading: true).contains("loading"))
        XCTAssertEqual(detail(loading: false, failure: "Free space and retry"), "Free space and retry")
    }
    func testUnknownDeletionDoesNotLeakOrClaimNoMutation() {
        let message = ErrorPresentation.message(for: AccountDeletionError.failed(statusCode: 503, detail: "relation private_table failed"))
        XCTAssertFalse(message.contains("private_table"))
        XCTAssertFalse(message.contains("Nothing was removed"))
        XCTAssertTrue(message.contains("Check your account"))
    }
    func testSupportIsShownOnlyForFailuresAnAdminCanInvestigate() {
        XCTAssertTrue(ErrorPresentation.shouldContactSupport(for: SupabaseError.apiError(statusCode: 503, message: "private upstream")))
        XCTAssertTrue(ErrorPresentation.shouldContactSupport(for: SupabaseError.apiError(statusCode: 403, message: "user_banned")))
        XCTAssertFalse(ErrorPresentation.shouldContactSupport(for: SupabaseError.apiError(statusCode: 429, message: "rate limit")))
        XCTAssertFalse(ErrorPresentation.shouldContactSupport(for: URLError(.notConnectedToInternet)))
        XCTAssertTrue(ErrorPresentation.shouldContactSupport(for: AccountDeletionError(statusCode: 503, body: Data("private database detail".utf8))))
        XCTAssertFalse(ErrorPresentation.shouldContactSupport(for: AccountDeletionError(statusCode: 400, body: Data("invalid request".utf8))))
        XCTAssertFalse(ErrorPresentation.shouldContactSupport(for: AccountDeletionError.activeSubscription))
    }
    @MainActor
    func testRetryCardHasPersistentFailedAndPausedStates() {
        let state = WhisperState()
        for phase in [OfflineModelPhase.failed, .paused, .cancelled] {
            state.phase = phase
            state.failureMessage = RecoveryError.modelUnavailable.localizedDescription
            XCTAssertFalse(state.isDownloading)
            XCTAssertFalse(state.isModelReady)
            XCTAssertNotNil(state.failureMessage)
        }
    }
}
