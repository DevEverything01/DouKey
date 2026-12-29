import Foundation
import MicAudio

/// Single-producer 5 ms LC3plus stream. Packet loss concealment is bounded.
/// A discontinuity in button data is handled independently by Radio.
public final class VoiceDecoder {
    private let state: OpaquePointer
    private var previous: UInt8?
    private var pcm = [Float](repeating: 0, count: Int(VM_SAMPLES))
    public private(set) var concealed = 0
    public private(set) var decoded = 0

    public init?() {
        guard let state = VMCodecCreate() else { return nil }
        self.state = state
    }

    deinit { VMCodecDestroy(state) }

    public func reset() {
        previous = nil
        VMCodecReset(state)
    }

    public func decode(sequence: UInt8, payload: ArraySlice<UInt8>, into output: inout [Float]) {
        guard payload.count == VM_BYTES else { return }
        if let previous {
            let stride = Int(sequence &- previous)
            if stride == 0 { return }
            if stride > Int(VM_MAX_PLC_FRAMES) + 1 {
                reset()
            } else {
                for _ in 1..<stride { append(nil, to: &output) }
            }
        }
        previous = sequence
        payload.withUnsafeBufferPointer { append($0.baseAddress, to: &output) }
    }

    private func append(_ bytes: UnsafePointer<UInt8>?, to output: inout [Float]) {
        let status = VMDecode(state, bytes, &pcm)
        if status == 0 { decoded += 1 } else { concealed += 1 }
        for sample in pcm {
            // Preserve low-level speech and soften peaks above 75% scale.
            let value = sample * 2
            guard status >= 0, value.isFinite else { output.append(0); continue }
            let excess = abs(value) - 0.75
            if excess <= 0 {
                output.append(value)
            } else {
                let peak = 1 - 0.25 / (1 + 4 * excess)
                output.append(value < 0 ? -peak : peak)
            }
        }
    }
}

/// Stage whole 5 ms frames on the decoder queue. A coalesced RFCOMM read
/// can represent seconds of PCM, even more with concealment. Publish full
/// batches as they become available instead of building that entire array.
public struct VoiceBatch {
    private var samples: [Float] = []
    private var first: UInt64 = 0
    public var buffered: Int { samples.count }
    public init() {}

    public mutating func decode(
        _ decoder: VoiceDecoder, sequence: UInt8, payload: ArraySlice<UInt8>, stamp: UInt64,
        emit: ([Float], UInt64) -> Void
    ) {
        if samples.isEmpty {
            first = stamp
            samples.reserveCapacity(5 * Int(VM_SAMPLES))
        }
        decoder.decode(sequence: sequence, payload: payload, into: &samples)
        let limit = Int(VM_MAX_SAMPLES)
        // At most one real frame plus four PLC frames can be added per call.
        if samples.count >= limit {
            let remainder = Array(samples.dropFirst(limit))
            samples.removeLast(remainder.count)
            emit(samples, first)
            samples = remainder
            first = stamp
        }
    }

    /// Coalesce small callbacks for at most four frames of continuous input.
    public mutating func finishRead(emit: ([Float], UInt64) -> Void) {
        guard samples.count >= 4 * Int(VM_SAMPLES) else { return }
        emit(samples, first)
        samples = []
    }
}
