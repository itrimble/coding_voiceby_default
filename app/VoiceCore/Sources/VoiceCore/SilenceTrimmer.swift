import Foundation

/// Trims leading and trailing silence from a 16 kHz mono recording before it goes to the
/// engine, and reports whether anything was said at all.
///
/// Why bother: AirPods give a half-second of dead air at the start while the Bluetooth link
/// switches to headset mode, and an empty or near-silent clip makes some models invent words.
/// Handy uses Silero for this; an energy gate is the light stand-in until a model is chosen.
public struct SilenceTrimmer: Equatable, Sendable {
    public var sampleRate: Int
    /// Frame length for the energy measurement.
    public var frameMs: Int
    /// A frame counts as speech when its RMS is this far (dB) above the noise floor.
    public var marginDB: Float
    /// Never treat anything quieter than this (dBFS) as speech, whatever the floor says.
    public var absoluteFloorDB: Float
    /// The noise floor is never assumed to be louder than this (dBFS, mean power).
    public var maxAssumedFloorDB: Float
    /// Speech must last at least this long to count (rejects clicks and key thumps).
    public var minSpeechMs: Int
    /// Audio kept before the first and after the last speech frame.
    public var padMs: Int

    public init(sampleRate: Int = 16_000, frameMs: Int = 20, marginDB: Float = 12,
                absoluteFloorDB: Float = -55, maxAssumedFloorDB: Float = -45,
                minSpeechMs: Int = 120, padMs: Int = 150) {
        self.sampleRate = sampleRate; self.frameMs = frameMs; self.marginDB = marginDB
        self.absoluteFloorDB = absoluteFloorDB; self.maxAssumedFloorDB = maxAssumedFloorDB
        self.minSpeechMs = minSpeechMs; self.padMs = padMs
    }

    public struct Outcome: Equatable, Sendable {
        /// The kept range, or nil when no speech was found.
        public let range: Range<Int>?
        public let noiseFloorDB: Float
        public var hasSpeech: Bool { range != nil }
    }

    public func analyse(_ samples: [Float]) -> Outcome {
        let frame = max(1, sampleRate * frameMs / 1000)
        guard samples.count >= frame else { return Outcome(range: nil, noiseFloorDB: -120) }
        let levels = stride(from: 0, to: samples.count - frame + 1, by: frame).map { start -> Float in
            var sum: Float = 0
            for i in start..<(start + frame) { sum += samples[i] * samples[i] }
            return 10 * log10(max(sum / Float(frame), 1e-12))
        }
        // Noise floor: the 10th percentile frame, so a clip that is mostly speech still has a floor.
        // Capped, because a clip that is loud from the first frame to the last (a short "yes", or
        // a long hold with no pause) has no quiet frames to measure; without the cap its own
        // speech would become the "floor" and the whole clip would be thrown away.
        let sorted = levels.sorted()
        let measured = sorted[min(sorted.count - 1, sorted.count / 10)]
        let floorDB = min(measured, maxAssumedFloorDB)
        let threshold = max(floorDB + marginDB, absoluteFloorDB)

        let minFrames = max(1, minSpeechMs / frameMs)
        var first: Int?, last: Int?
        var run = 0
        for (i, level) in levels.enumerated() {
            if level >= threshold {
                run += 1
                if run >= minFrames {
                    if first == nil { first = i - run + 1 }
                    last = i
                }
            } else {
                run = 0
            }
        }
        guard let f = first, let l = last else { return Outcome(range: nil, noiseFloorDB: floorDB) }
        let pad = sampleRate * padMs / 1000
        let lower = max(0, f * frame - pad)
        let upper = min(samples.count, (l + 1) * frame + pad)
        return Outcome(range: lower..<upper, noiseFloorDB: floorDB)
    }

    public func trim(_ samples: [Float]) -> [Float]? {
        guard let range = analyse(samples).range else { return nil }
        return Array(samples[range])
    }
}
