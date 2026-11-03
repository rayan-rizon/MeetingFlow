#if DEBUG
import Foundation

/// Paired, bounded float32 captures for repeatable acoustic regression probes.
struct PCMReplayRecording: Sendable {
    let microphone: [Float]
    let system: [Float]

    private static let byteLimit = 120 * 16_000 * 4

    /// Keep delivery and hardware sample time distinct for offline alignment.
    nonisolated static func captureCSVLine(_ chunk: AudioChunk) -> String {
        let captureEnd = chunk.captureEndTimestamp.map { String($0.timeIntervalSince1970) } ?? ""
        return "\(chunk.timestamp.timeIntervalSince1970),\(chunk.samples.count),\(captureEnd)\n"
    }

    nonisolated static func isValidName(_ name: String) -> Bool {
        name.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) == (name.startIndex..<name.endIndex)
    }

    nonisolated static func load(from directory: URL) -> PCMReplayRecording? {
        guard let mic = readBounded(directory.appendingPathComponent("mic.f32")),
              let sys = readBounded(directory.appendingPathComponent("sys.f32")) else { return nil }
        return decode(mic: mic, system: sys)
    }

    nonisolated static func decode(mic: Data, system: Data) -> PCMReplayRecording? {
        guard mic.count == system.count,
              let microphone = samples(mic), let speaker = samples(system) else { return nil }
        return PCMReplayRecording(microphone: microphone, system: speaker)
    }

    private nonisolated static func readBounded(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: byteLimit + 1), data.count <= byteLimit else { return nil }
        return data
    }

    private nonisolated static func samples(_ data: Data) -> [Float]? {
        guard !data.isEmpty, data.count % 4 == 0, data.count <= byteLimit else { return nil }
        let samples = data.withUnsafeBytes { raw in
            (0..<(data.count / 4)).map {
                Float(bitPattern: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self).littleEndian)
            }
        }
        return samples.allSatisfy(\.isFinite) ? samples : nil
    }
}
#endif
