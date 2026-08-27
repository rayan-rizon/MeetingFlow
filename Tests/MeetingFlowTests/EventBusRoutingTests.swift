import Combine
import XCTest
@testable import MeetingFlow

/// The audio pipeline publishes ~16 events a second, five of them carrying a
/// 4800-sample array. Every one of those crossing onto the main queue for every
/// subscriber — only to be filtered out there — is what made transcription
/// appear uniformly slow no matter which engine was selected: audio queued
/// behind SwiftUI rendering, and no model can recover time lost before it runs.
///
/// These tests pin the routing property that fixes it: an event a subscriber
/// filtered out must never reach that subscriber's queue at all.
final class EventBusRoutingTests: XCTestCase {

    private var cancellables = Set<AnyCancellable>()

    override func tearDown() {
        cancellables.removeAll()
        super.tearDown()
    }

    private func chunk() -> AudioChunk {
        AudioChunk(samples: [Float](repeating: 0.01, count: 4_800))
    }

    /// The regression itself: a filtered-out event must not be delivered.
    func testFilteredOutEventsAreNeverDelivered() {
        let unwanted = expectation(description: "audio chunk must not be delivered")
        unwanted.isInverted = true

        EventBus.shared.subscribe(
            filter: { event in
                if case .speechStarted = event { return true }
                return false
            }
        ) { event in
            if case .audioChunkReady = event { unwanted.fulfill() }
        }
        .store(in: &cancellables)

        for _ in 0..<20 { EventBus.shared.publish(.audioChunkReady(chunk())) }

        wait(for: [unwanted], timeout: 0.5)
    }

    /// …while the events it does want still arrive, on the requested queue.
    func testMatchingEventsStillArriveOnTheSubscriberQueue() {
        let delivered = expectation(description: "wanted event delivered")

        EventBus.shared.subscribe(
            filter: { event in
                if case .speechStarted = event { return true }
                return false
            }
        ) { _ in
            XCTAssertTrue(Thread.isMainThread, "default subscribe delivers on main")
            delivered.fulfill()
        }
        .store(in: &cancellables)

        EventBus.shared.publish(.speechStarted)
        wait(for: [delivered], timeout: 2)
    }

    /// The microphone lane must not be woken by the system-audio lane. Both
    /// streams used to land on both queues before being discarded.
    func testMicrophoneLaneIgnoresSystemAudioChunks() {
        let crossTalk = expectation(description: "system chunk must not reach the mic lane")
        crossTalk.isInverted = true
        let delivered = expectation(description: "mic chunk delivered")

        EventBus.shared.subscribeToAudioChunks { received in
            // Distinguishable by length: the mic chunk below is a different size.
            if received.samples.count == 1_234 { crossTalk.fulfill() } else { delivered.fulfill() }
        }
        .store(in: &cancellables)

        EventBus.shared.publish(
            .systemAudioChunkReady(AudioChunk(samples: [Float](repeating: 0.01, count: 1_234)))
        )
        EventBus.shared.publish(.audioChunkReady(chunk()))

        wait(for: [crossTalk, delivered], timeout: 2)
    }

    /// A transcription subscriber must not be woken by the audio streams.
    func testTranscriptionSubscriberIgnoresAudioTraffic() {
        let unwanted = expectation(description: "audio must not reach transcription subscriber")
        unwanted.isInverted = true

        EventBus.shared.subscribeToTranscriptions { _ in unwanted.fulfill() }
            .store(in: &cancellables)

        for _ in 0..<20 {
            EventBus.shared.publish(.audioChunkReady(chunk()))
            EventBus.shared.publish(.audioLevel(rms: 0.2))
        }

        wait(for: [unwanted], timeout: 0.5)
    }

    func testConcurrentPublishersDeliverEveryMatchingEvent() {
        let eventCount = 200
        let delivered = expectation(description: "all concurrent events delivered")
        delivered.expectedFulfillmentCount = eventCount
        let deliveryQueue = DispatchQueue(label: "EventBusRoutingTests.delivery")

        EventBus.shared.subscribe(
            on: deliveryQueue,
            filter: { event in
                if case .audioLevel = event { return true }
                return false
            }
        ) { _ in
            delivered.fulfill()
        }
        .store(in: &cancellables)

        DispatchQueue.concurrentPerform(iterations: eventCount) { index in
            EventBus.shared.publish(.audioLevel(rms: Float(index) / Float(eventCount)))
        }

        wait(for: [delivered], timeout: 3)
    }
}
