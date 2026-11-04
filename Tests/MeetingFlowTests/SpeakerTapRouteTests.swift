import CoreAudio
import XCTest
@testable import MeetingFlow

/// The speaker tap must report an output change that lands while it is being
/// built. The change fires before the tap's own listener exists, so only
/// comparing the device afterwards can see it.
@available(macOS 14.2, *)
final class SpeakerTapRouteTests: XCTestCase {
    private final class Devices: @unchecked Sendable {
        private let lock = NSLock()
        private var sequence: [AudioObjectID]
        init(_ sequence: [AudioObjectID]) { self.sequence = sequence }
        /// Each call returns the next value; the last one repeats.
        func next() -> AudioObjectID {
            lock.withLock { sequence.count > 1 ? sequence.removeFirst() : sequence[0] }
        }
    }

    private final class Interruptions: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    private func start(_ devices: Devices, _ interruptions: Interruptions) throws -> SystemAudioTapSession {
        let session = SystemAudioTapSession(
            currentOutputDevice: { devices.next() },
            onSamples: { _, _ in }, onOutput: {}, onInterrupted: { interruptions.add() })
        do { try session.start() } catch { throw XCTSkip("Core Audio taps are unavailable here: \(error)") }
        return session
    }

    func testAnOutputChangeDuringTheBuildIsReported() throws {
        // Baseline read: device 10. Every read afterwards: device 20.
        let interruptions = Interruptions()
        let session = try start(Devices([10, 20]), interruptions)
        defer { session.stop() }
        let reported = expectation(description: "interruption reported")
        DispatchQueue.global().async {
            while interruptions.count == 0 { usleep(20_000) }
            reported.fulfill()
        }
        wait(for: [reported], timeout: 3)
    }

    func testAStableOutputIsNeverReported() throws {
        let interruptions = Interruptions()
        let session = try start(Devices([10]), interruptions)
        defer { session.stop() }
        Thread.sleep(forTimeInterval: 2.5)
        XCTAssertEqual(interruptions.count, 0)
    }

    func testAChangeIsReportedOnlyOncePerTap() throws {
        let interruptions = Interruptions()
        let session = try start(Devices([10, 20]), interruptions)
        defer { session.stop() }
        Thread.sleep(forTimeInterval: 2.5)
        XCTAssertEqual(interruptions.count, 1, "the owner rebuilds on the first report; more would only queue noise")
    }
}
