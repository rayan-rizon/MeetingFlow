import XCTest
@testable import MeetingFlow

final class CompanionProtocolTests: XCTestCase {
    private func maskedFrame(_ text: String, opcode: UInt8 = 0x1) -> Data {
        let payload = Array(text.utf8)
        var frame: [UInt8] = [0x80 | opcode]
        if payload.count < 126 { frame.append(0x80 | UInt8(payload.count)) }
        else { frame += [0x80 | 126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)] }
        let mask: [UInt8] = [0x12, 0x34, 0x56, 0x78]
        frame += mask
        frame += payload.enumerated().map { $0.element ^ mask[$0.offset % 4] }
        return Data(frame)
    }

    func testFramesArrivingSplitOrTogetherAreAllRead() throws {
        var buffer = maskedFrame("one") + maskedFrame(String(repeating: "x", count: 300))
        let whole = buffer
        buffer = whole.prefix(4)
        XCTAssertNil(try WebSocketFrameReader.next(from: &buffer), "waits for the rest")
        buffer = whole
        XCTAssertEqual(try WebSocketFrameReader.next(from: &buffer)?.payload, Data("one".utf8))
        XCTAssertEqual(try WebSocketFrameReader.next(from: &buffer)?.payload.count, 300)
        XCTAssertTrue(buffer.isEmpty)
    }

    func testUnmaskedOrHugeFramesAreRefused() {
        var unmasked = Data([0x81, 0x03]) + Data("abc".utf8)
        XCTAssertThrowsError(try WebSocketFrameReader.next(from: &unmasked))
        var huge = Data([0x81, 0x80 | 127, 0, 0, 0, 0, 0x10, 0, 0, 0])
        XCTAssertThrowsError(try WebSocketFrameReader.next(from: &huge))
    }

    private let key = Data((0..<32).map { UInt8($0) })

    private func envelope(_ object: [String: Any], key: Data, tamper: Bool = false) -> String {
        let iv = Data((0..<16).map { UInt8(200 - $0) })
        let plaintext = try! JSONSerialization.data(withJSONObject: object)
        var ciphertext = CompanionCommandDecoder.keystreamXOR(plaintext, key: key, nonce: iv)
        var tagInput = Data(CompanionCommandDecoder.tagLabel.utf8)
        tagInput.append(iv); tagInput.append(ciphertext)
        let tag = LocalWebServer.hmacSHA256(tagInput, keyData: key)
        if tamper { ciphertext[0] ^= 0x01 }
        let json: [String: Any] = ["type": "encrypted_command",
                                   "iv": LocalWebServer.base64URLEncode(iv),
                                   "ciphertext": LocalWebServer.base64URLEncode(ciphertext),
                                   "tag": LocalWebServer.base64URLEncode(tag)]
        return String(data: try! JSONSerialization.data(withJSONObject: json), encoding: .utf8)!
    }

    func testSignedCommandsAreAcceptedOnce() {
        var decoder = CompanionCommandDecoder()
        let now = Date()
        let sent = now.timeIntervalSince1970 * 1000
        let refine = envelope(["id": "a1", "sent": sent, "command": "refine", "index": 2], key: key)
        XCTAssertEqual(decoder.decode(refine, key: key, now: now), .refine(index: 2))
        XCTAssertNil(decoder.decode(refine, key: key, now: now), "a replayed command is refused")
        let ask = envelope(["id": "a2", "sent": sent, "command": "ask", "text": "  why Redis?  "], key: key)
        XCTAssertEqual(decoder.decode(ask, key: key, now: now), .ask(text: "why Redis?"))
    }

    func testForgedStaleOrTamperedCommandsAreRefused() {
        var decoder = CompanionCommandDecoder()
        let now = Date()
        let sent = now.timeIntervalSince1970 * 1000
        let otherKey = Data(repeating: 7, count: 32)
        XCTAssertNil(decoder.decode(envelope(["id": "b1", "sent": sent, "command": "answer_now"], key: otherKey), key: key, now: now))
        XCTAssertNil(decoder.decode(envelope(["id": "b2", "sent": sent - 120_000, "command": "answer_now"], key: key), key: key, now: now))
        XCTAssertNil(decoder.decode(envelope(["id": "b3", "sent": sent, "command": "answer_now"], key: key, tamper: true), key: key, now: now))
        XCTAssertNil(decoder.decode(envelope(["id": "b4", "sent": sent, "command": "delete_everything"], key: key), key: key, now: now))
        XCTAssertEqual(decoder.decode(envelope(["id": "b5", "sent": sent, "command": "capture_screen"], key: key), key: key, now: now), .captureScreen)
    }

    func testThePhoneCanReadTheStackAndRunAFollowUpButOnlyKeys1To6() {
        var decoder = CompanionCommandDecoder()
        let key = Data(repeating: 9, count: 32)
        let now = Date()
        let sent = now.timeIntervalSince1970 * 1000
        XCTAssertEqual(decoder.decode(envelope(["id": "c1", "sent": sent, "command": "read_stack"], key: key), key: key, now: now), .readStack)
        XCTAssertEqual(decoder.decode(envelope(["id": "c2", "sent": sent, "command": "capture_follow_up", "index": 3], key: key), key: key, now: now),
                       .captureFollowUp(index: 3))
        XCTAssertNil(decoder.decode(envelope(["id": "c3", "sent": sent, "command": "capture_follow_up", "index": 7], key: key), key: key, now: now))
        XCTAssertNil(decoder.decode(envelope(["id": "c4", "sent": sent, "command": "capture_follow_up"], key: key), key: key, now: now))
    }

    /// Produced by the phone page's own JavaScript (companion.html) with key
    /// bytes 0…31: the two sides must agree on every byte.
    func testACommandEncryptedByThePhonePageIsAccepted() {
        var decoder = CompanionCommandDecoder()
        let envelope = "{\"type\":\"encrypted_command\",\"iv\":\"yMfGxcTDwsHAv769vLu6uQ\",\"ciphertext\":\"-ixFyFN96BG0keT53InnyBmxHUOuNwdhT3fWw9X56s_-qs0eD2OmNRWhI_gOQt5X8OtxuFzy2dMBjukEyrg\",\"tag\":\"6yADVZJrnZhwWnj2JrK-ppqDwKhOr6BO0x53ezm7eyE\"}"
        let sent = Date(timeIntervalSince1970: 1_760_745_600)
        XCTAssertEqual(decoder.decode(envelope, key: key, now: sent), .refine(index: 3))
    }
}
