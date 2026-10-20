import Foundation

// MARK: - Incoming WebSocket frames

/// Reads client → server WebSocket frames (RFC 6455) from a byte buffer.
///
/// The companion page used to be receive-only, so incoming bytes were treated
/// as a heartbeat and never parsed. The phone now sends commands, which can
/// arrive split across reads or several to a read.
struct WebSocketFrameReader {
    enum Opcode: UInt8 { case continuation = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10 }

    struct Frame: Equatable {
        let opcode: UInt8
        let payload: Data
    }

    enum Failure: Error, Equatable { case tooLarge, unmasked }

    /// Commands are small; a phone screenshot is never sent this way.
    static let maximumPayload = 64 * 1024

    /// Removes and returns the first complete frame, nil if more bytes are
    /// needed. Client frames must be masked (RFC 6455 §5.1).
    static func next(from buffer: inout Data) throws -> Frame? {
        let bytes = [UInt8](buffer)
        guard bytes.count >= 2 else { return nil }
        let opcode = bytes[0] & 0x0F
        let masked = bytes[1] & 0x80 != 0
        var length = Int(bytes[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard bytes.count >= 4 else { return nil }
            length = Int(bytes[2]) << 8 | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return nil }
            var value: UInt64 = 0
            for index in 2..<10 { value = value << 8 | UInt64(bytes[index]) }
            guard value <= UInt64(maximumPayload) else { throw Failure.tooLarge }
            length = Int(value)
            offset = 10
        }
        guard length <= maximumPayload else { throw Failure.tooLarge }
        guard masked else { throw Failure.unmasked }
        guard bytes.count >= offset + 4 + length else { return nil }
        let mask = Array(bytes[offset..<offset + 4])
        offset += 4
        var payload = [UInt8](repeating: 0, count: length)
        for index in 0..<length { payload[index] = bytes[offset + index] ^ mask[index % 4] }
        buffer.removeFirst(offset + length)
        return Frame(opcode: opcode, payload: Data(payload))
    }
}

// MARK: - Commands from the phone

/// What the phone can ask the Mac to do.
enum CompanionCommand: Equatable {
    case answerNow
    case refine(index: Int)
    case ask(text: String)
    case captureScreen
    case clearAttachment
    /// Read the screenshot stack as one screen (the composer's Read as one).
    case readStack
    /// Run the capture follow-up at a 1-based position (keys 1–6 on the computer).
    case captureFollowUp(index: Int)
}

/// Verifies, decrypts and parses a command envelope from the paired phone.
///
/// The same pairing key and construction as the Mac → phone frames, with
/// separate labels so a frame the Mac sent can never be replayed back as a
/// command. Each command carries a random id and the time it was sent; old or
/// repeated ids are refused.
struct CompanionCommandDecoder {
    static let tagLabel = "mf-v1-command"
    static let streamLabel = "mf-v1-command-stream"
    static let maximumAge: TimeInterval = 60
    static let rememberedIDs = 256

    private var seenIDs: [String] = []

    mutating func decode(_ text: String, key: Data, now: Date = Date()) -> CompanionCommand? {
        guard let data = text.data(using: .utf8),
              let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              envelope["type"] as? String == "encrypted_command",
              let iv = (envelope["iv"] as? String).flatMap(Self.base64URLDecode),
              let ciphertext = (envelope["ciphertext"] as? String).flatMap(Self.base64URLDecode),
              let tag = (envelope["tag"] as? String).flatMap(Self.base64URLDecode),
              iv.count == 16 else { return nil }

        var tagInput = Data(Self.tagLabel.utf8)
        tagInput.append(iv)
        tagInput.append(ciphertext)
        guard Self.constantTimeEquals(LocalWebServer.hmacSHA256(tagInput, keyData: key), tag) else { return nil }

        let plaintext = Self.keystreamXOR(ciphertext, key: key, nonce: iv)
        guard let object = try? JSONSerialization.jsonObject(with: plaintext) as? [String: Any],
              let id = object["id"] as? String, !id.isEmpty,
              let sentMs = object["sent"] as? Double,
              abs(now.timeIntervalSince1970 - sentMs / 1000) <= Self.maximumAge,
              !seenIDs.contains(id) else { return nil }
        seenIDs.append(id)
        if seenIDs.count > Self.rememberedIDs { seenIDs.removeFirst(seenIDs.count - Self.rememberedIDs) }
        return Self.command(from: object)
    }

    static func command(from object: [String: Any]) -> CompanionCommand? {
        switch object["command"] as? String {
        case "answer_now": return .answerNow
        case "refine":
            guard let index = object["index"] as? Int, (0..<10).contains(index) else { return nil }
            return .refine(index: index)
        case "ask":
            let text = (object["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .ask(text: String(text.prefix(2000)))
        case "capture_screen": return .captureScreen
        case "clear_attachment": return .clearAttachment
        case "read_stack": return .readStack
        case "capture_follow_up":
            guard let index = object["index"] as? Int, (1...6).contains(index) else { return nil }
            return .captureFollowUp(index: index)
        default: return nil
        }
    }

    /// The phone's encryption, for tests: the same keystream with the command labels.
    static func keystreamXOR(_ input: Data, key: Data, nonce: Data) -> Data {
        let bytes = Array(input)
        var output = [UInt8](repeating: 0, count: bytes.count)
        var offset = 0
        var counter: UInt32 = 0
        while offset < bytes.count {
            var blockInput = Data(streamLabel.utf8)
            blockInput.append(nonce)
            var bigEndian = counter.bigEndian
            withUnsafeBytes(of: &bigEndian) { blockInput.append(contentsOf: $0) }
            for byte in LocalWebServer.hmacSHA256(blockInput, keyData: key) where offset < bytes.count {
                output[offset] = bytes[offset] ^ byte
                offset += 1
            }
            counter += 1
        }
        return Data(output)
    }

    static func base64URLDecode(_ value: String) -> Data? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }

    static func constantTimeEquals(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }
}
