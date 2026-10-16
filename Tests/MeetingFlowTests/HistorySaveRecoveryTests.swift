import Foundation
import XCTest
@testable import MeetingFlow

private final class WriteFailureSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var fail = true
    func allowWrites() { lock.lock(); fail = false; lock.unlock() }
    func write(_ data: Data, _ url: URL, _ context: String) throws {
        lock.lock(); let shouldFail = fail; lock.unlock()
        if shouldFail { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError) }
        try data.write(to: url, options: .atomic)
    }
}

@MainActor
final class HistorySaveRecoveryTests: XCTestCase {
    func testFailedSessionRemainsInMemoryAndRetrySavesWithoutDuplicate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let control = WriteFailureSwitch()
        let store = SessionStore(storageDirectory: root, writer: control.write)
        store.saveSession(turns: [.init(speaker: .candidate, text: "fixture", confidence: 1)], profileName: "Fixture")
        store.flushPendingWrites()
        for _ in 0..<50 where store.persistenceError == nil { await Task.yield() }
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(store.sessions.count, 1)
        let id = try XCTUnwrap(store.summaries.first?.id)
        control.allowWrites()
        store.retryFailedWrites()
        store.flushPendingWrites()
        for _ in 0..<50 where store.persistenceError != nil { await Task.yield() }
        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(store.summaries.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions/\(id.uuidString).json").path))
    }
    func testDeletingFailedSessionCannotResurrectItOnRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let control = WriteFailureSwitch()
        let store = SessionStore(storageDirectory: root, writer: control.write)
        store.saveSession(turns: [.init(speaker: .candidate, text: "fixture", confidence: 1)], profileName: "Fixture")
        let id = try XCTUnwrap(store.summaries.first?.id)
        store.deleteSession(id: id)
        store.flushPendingWrites()
        for _ in 0..<50 { await Task.yield() }
        control.allowWrites()
        store.retryFailedWrites()
        store.flushPendingWrites()
        XCTAssertTrue(store.summaries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions/\(id.uuidString).json").path))
    }
}
