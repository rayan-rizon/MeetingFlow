import Foundation
import MeetingFlowCore

/// Retains fractional phase and FIR history across hardware callbacks.
final class StreamingSystemAudioConverter {
    private let core = StreamingResampler()
    func process(_ samples: [Float], sourceRate: Double) -> [Float] {
        guard sourceRate.isFinite, (8_000...192_000).contains(sourceRate) else { return [] }
        return core.process(samples: samples, sourceRate: UInt32(sourceRate.rounded()))
    }
    static func filterDelay(sourceRate: Double) -> TimeInterval {
        sourceRate == 16_000 ? 0 : 31 / sourceRate
    }
}
