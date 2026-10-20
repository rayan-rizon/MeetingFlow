import XCTest
@testable import MeetingFlow

final class BasicSyncTests: XCTestCase {
    private let old: [String: SyncValue] = ["extraContext": .string("Original")]
    private let local: [String: SyncValue] = ["extraContext": .string("Local edit")]
    private let remote: [String: SyncValue] = ["extraContext": .string("Remote edit")]

    func testOfflineEditUploadsOnlyWhenCloudStillMatchesBaseline() {
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: old, remote: old), .upload)
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: old, remote: remote), .conflict)
    }
    func testUneditedDeviceAcceptsRemoteEditAndDeletion() {
        XCTAssertEqual(BasicSyncDecision.decide(local: old, base: old, remote: remote), .acceptRemote)
        XCTAssertEqual(BasicSyncDecision.decide(local: old, base: old, remote: nil), .acceptRemote)
    }
    func testDeletionCannotEraseAnOfflineEditWithoutReview() {
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: old, remote: nil), .conflict)
        XCTAssertEqual(BasicSyncDecision.decide(local: nil, base: old, remote: remote), .conflict)
    }
    func testIdenticalConcurrentEditsConvergeWithoutConflict() {
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: old, remote: local), .acceptRemote)
        XCTAssertEqual(BasicSyncDecision.decide(local: nil, base: old, remote: nil), .acceptRemote)
    }
    func testFirstUploadAndUnseenRemoteRecord() {
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: nil, remote: nil), .upload)
        XCTAssertEqual(BasicSyncDecision.decide(local: nil, base: nil, remote: remote), .acceptRemote)
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: nil, remote: remote), .conflict)
    }
    func testCanonicalProfileFromWebDecodesIncludingMeetingContext() throws {
        let data = Data(#"{"id":"d0b20000-0000-4000-8000-000000000001","profileName":"Client prep","industry":"Tech","role":"Engineer","experienceLevel":"Mid-Level","meetingType":"Client / Support Call","tone":"Formal & Professional","length":"Concise & Direct","useBulletPoints":true,"simpleLanguage":false,"extraContext":"Keep promises realistic","resumeText":"CV text","companyName":"Example","jobDescription":"Role description","jobPostURL":"","interviewLanguage":"bn","meetingContext":{"goal":"Agree scope","agenda":"Timeline","reference":"Proposal","boundaries":"No new commitments"}}"#.utf8)
        let profile = try JSONDecoder().decode(UserProfile.self, from: data)
        XCTAssertEqual(profile.meetingContext?.goal, "Agree scope")
        XCTAssertEqual(profile.interviewLanguage, "bn")
        XCTAssertEqual(profile.length, .concise)
        let wire = try JSONDecoder().decode([String: SyncValue].self, from: data)
        // A native decode/encode must retain the web/Windows wire identity exactly.
        XCTAssertEqual(try BasicSyncProfileWire.payload(for: profile), wire)
        XCTAssertEqual(try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(wire)), profile)
    }
    func testPreviouslyUnsyncedDeviceCannotResurrectDeletedCloudProfile() {
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: nil, remote: nil, remoteWasDeleted: true), .conflict)
    }
    func testExplicitKeepLocalCanRestoreAReviewedTombstone() {
        XCTAssertEqual(BasicSyncDecision.decide(local: local, base: nil, remote: nil, remoteWasDeleted: true, hasBaseline: true), .upload)
    }
    func testTombstoneHidesItsPayloadAndSettingsKeepTheirTypes() throws {
        let tombstone = BasicSyncRecord(record_key: "profile:test", revision: 2, payload: [:], deleted: true)
        XCTAssertNil(tombstone.livePayload)
        let payload: [String: SyncValue] = ["value": .bool(false)]
        XCTAssertEqual(try JSONDecoder().decode([String: SyncValue].self, from: JSONEncoder().encode(payload)), payload)
    }
}
