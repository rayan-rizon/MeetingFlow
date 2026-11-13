import CoreAudio
import Foundation
import XCTest
@testable import MeetingFlow

final class AcousticEchoFrontEndTests: XCTestCase {
    private func cloudMeeting(_ preference: EchoCancellationPreference = .automatic) -> MeetingEchoFrontEnd {
        let frontend = MeetingEchoFrontEnd()
        frontend.beginMeeting()
        frontend.configure(preference: preference, capturesSystemAudio: true, micStreamsToCloud: true)
        return frontend
    }

    private func chunk(_ level: Float, endingAt seconds: Double, count: Int = 4800) -> AudioChunk {
        AudioChunk(samples: [Float](repeating: level, count: count),
                   captureEndTimestamp: Date(timeIntervalSince1970: seconds))
    }

    /// Plays a reference under each capture until the neural backend answers
    /// within its budget (its first capture may still be loading the model).
    private func firstProcessedCapture(_ frontend: MeetingEchoFrontEnd, from start: Double = 1_000) -> AudioChunk? {
        for index in 1...100 {
            let end = start + Double(index) * AppConfig.audioChunkDuration
            frontend.render(chunk(0.04, endingAt: end))
            let result = frontend.capture(chunk(0.025, endingAt: end))
            if result.echoProcessed { return result }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return nil
    }

    func testAutomaticModeCancelsEchoOnACloudMicLaneThatHearsPlayback() {
        let frontend = cloudMeeting()
        XCTAssertEqual(frontend.decision, .cancel)
        let processed = firstProcessedCapture(frontend)
        XCTAssertNotNil(processed, frontend.diagnostics)
        XCTAssertEqual(processed?.samples.count, 4800)
        let report = frontend.report
        XCTAssertGreaterThanOrEqual(report.processed, 1)
        XCTAssertEqual(report.processingCount, report.processed)
        XCTAssertGreaterThan(report.maxProcessingMillis, 0)
        XCTAssertTrue(frontend.diagnostics.contains("mode=automatic"), frontend.diagnostics)
    }

    func testOnlyAnOSReportedHeadsetBypassesTheCancellerUntilTheRouteChanges() {
        let frontend = cloudMeeting()
        frontend.setOutputRoute(.init(kind: .headphones, detail: "blue"))
        XCTAssertEqual(frontend.decision, .headphones)
        XCTAssertTrue(frontend.diagnostics.contains("output=headphones(blue)"), frontend.diagnostics)
        let voice = chunk(0.025, endingAt: 500)
        frontend.render(chunk(0.04, endingAt: 500))
        let bypassed = frontend.capture(voice)
        XCTAssertFalse(bypassed.echoProcessed)
        XCTAssertEqual(bypassed.samples, voice.samples)
        XCTAssertEqual(frontend.report.headphones, 1)
        frontend.setOutputRoute(.init(kind: .speakers, detail: "bltn/ispk"))
        XCTAssertEqual(frontend.decision, .cancel)
        XCTAssertNotNil(firstProcessedCapture(frontend, from: 600), frontend.diagnostics)
    }

    /// Laptop speakers read as "headphones" by the level judge let the
    /// speaker's words into the user's transcript (2026-11-13).
    func testTheRoomEchoJudgeNeverSwitchesTheCancellerOff() {
        let frontend = cloudMeeting()
        frontend.setOutputRoute(.init(kind: .speakers, detail: "bltn/ispk"))
        frontend.setRoomEchoes(false)
        XCTAssertEqual(frontend.decision, .cancel)
        frontend.setOutputRoute(.init(kind: .unknown, detail: "grup"))
        XCTAssertEqual(frontend.decision, .cancel)
        XCTAssertTrue(frontend.diagnostics.contains("roomEchoes=false"), frontend.diagnostics)
    }

    func testOutputDevicesAreHeadphonesOnlyWhenCoreAudioSaysSo() {
        let builtIn = kAudioDeviceTransportTypeBuiltIn
        XCTAssertEqual(AudioOutputRoute.kind(transport: kAudioDeviceTransportTypeBluetooth, dataSource: nil), .headphones)
        XCTAssertEqual(AudioOutputRoute.kind(transport: kAudioDeviceTransportTypeBluetoothLE, dataSource: nil), .headphones)
        XCTAssertEqual(AudioOutputRoute.kind(transport: builtIn, dataSource: AudioOutputRoute.headphonesJack), .headphones)
        XCTAssertEqual(AudioOutputRoute.kind(transport: builtIn, dataSource: AudioOutputRoute.internalSpeaker), .speakers)
        XCTAssertEqual(AudioOutputRoute.kind(transport: builtIn, dataSource: nil), .unknown)
        for other in [kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort,
                      kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeUnknown] {
            XCTAssertEqual(AudioOutputRoute.kind(transport: other, dataSource: AudioOutputRoute.headphonesJack), .unknown)
        }
        XCTAssertEqual(AudioOutputRoute.fourCC(AudioOutputRoute.headphonesJack), "hdpn")
    }

    func testTheOnDeviceMicPathKeepsItsOwnEchoHandling() {
        let frontend = MeetingEchoFrontEnd()
        frontend.beginMeeting()
        frontend.configure(preference: .automatic, capturesSystemAudio: true, micStreamsToCloud: false)
        XCTAssertEqual(frontend.decision, .onDeviceMic)
        frontend.render(chunk(0.04, endingAt: 10))
        let voice = chunk(0.025, endingAt: 10)
        let result = frontend.capture(voice)
        XCTAssertFalse(result.echoProcessed)
        XCTAssertEqual(result.samples, voice.samples)
        XCTAssertEqual(frontend.report.disabled, 1)
    }

    func testWithoutCapturedPlaybackThereIsNothingToCancel() {
        let frontend = MeetingEchoFrontEnd()
        frontend.beginMeeting()
        frontend.configure(preference: .automatic, capturesSystemAudio: false, micStreamsToCloud: true)
        XCTAssertEqual(frontend.decision, .noSystemAudio)
    }

    func testAStoredPreferenceForcesTheCancellerOnOrOffAndItsAbsenceIsAutomatic() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AcousticEchoFrontEndTests"))
        defaults.removePersistentDomain(forName: "AcousticEchoFrontEndTests")
        XCTAssertEqual(MeetingEchoFrontEnd.storedPreference(in: defaults), .automatic)
        defaults.set(true, forKey: MeetingEchoFrontEnd.preferenceKey)
        XCTAssertEqual(MeetingEchoFrontEnd.storedPreference(in: defaults), .forcedOn)
        defaults.set(false, forKey: MeetingEchoFrontEnd.preferenceKey)
        XCTAssertEqual(MeetingEchoFrontEnd.storedPreference(in: defaults), .forcedOff)
        defaults.removePersistentDomain(forName: "AcousticEchoFrontEndTests")

        let forcedOff = cloudMeeting(.forcedOff)
        XCTAssertEqual(forcedOff.decision, .forcedOff)
        forcedOff.render(chunk(0.04, endingAt: 20))
        XCTAssertFalse(forcedOff.capture(chunk(0.025, endingAt: 20)).echoProcessed)

        let forcedOn = MeetingEchoFrontEnd()
        forcedOn.beginMeeting()
        forcedOn.configure(preference: .forcedOn, capturesSystemAudio: true, micStreamsToCloud: false)
        XCTAssertEqual(forcedOn.decision, .cancel)
        XCTAssertNotNil(firstProcessedCapture(forcedOn), forcedOn.diagnostics)
    }

    func testNativeFragmentsReachWorkerBeforeIndependentlyPhasedCapture() {
        let frontend = cloudMeeting()
        var rendered = 0, captured = 0, fragment = 0
        var processed = false
        // One continuous stream: render in native-sized fragments, capture in
        // STT-sized chunks a little behind, until the model has loaded.
        while !processed, captured < 100 * 4800 {
            while rendered < captured + 4800 + 1600 {
                let size = fragment % 3 == 0 ? 170 : 171
                fragment += 1
                rendered += size
                frontend.render(AudioChunk(samples: [Float](repeating: 0.04, count: size),
                    captureEndTimestamp: Date(timeIntervalSince1970: 10 + Double(rendered) / 16_000)))
            }
            captured += 4800
            let result = frontend.capture(AudioChunk(samples: [Float](repeating: 0.025, count: 4800),
                captureEndTimestamp: Date(timeIntervalSince1970: 10 + Double(captured) / 16_000)))
            XCTAssertEqual(result.samples.count, 4800)
            processed = result.echoProcessed
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertTrue(processed, frontend.diagnostics)
    }

    func testUnstampedAudioCannotUseEchoProcessingAndIsCountedAsNotAdmitted() {
        let frontend = cloudMeeting()
        let original = AudioChunk(samples: [Float](repeating: 0.04, count: 4800))
        XCTAssertEqual(frontend.capture(original).samples, original.samples)
        XCTAssertFalse(frontend.capture(original).echoProcessed)
        XCTAssertEqual(frontend.report.notAdmitted, 2)
    }
}
