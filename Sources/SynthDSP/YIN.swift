/// YIN fundamental-frequency estimator.
///
/// de Cheveigné & Kawahara, "YIN, a fundamental frequency estimator for speech
/// and music", JASA 111(4), 2002. Implemented from the paper's steps 1-5:
/// difference function, cumulative mean normalized difference (CMND), absolute
/// threshold, parabolic interpolation. Step 6 (best local estimate) is left out.
///
/// The voice builder uses this to label pitch on corpus audio, so its output
/// has to be deterministic: no randomness, no platform-dependent reductions.
public struct YINPitchTracker: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Lowest pitch searched. 50 Hz sits below adult male speech.
        public var minimumFrequency: Double = 50
        /// Highest pitch searched. 500 Hz covers adult and child speech.
        public var maximumFrequency: Double = 500
        /// CMND dip below this counts as periodic. The paper uses 0.1.
        public var threshold: Float = 0.1
        /// Above this CMND minimum the frame is called unvoiced. Frames that
        /// miss `threshold` but still dip below this keep their global minimum.
        public var unvoicedCeiling: Float = 0.35
        /// Frame hop. 5 ms is the usual resolution for prosody labelling.
        public var hopSeconds: Double = 0.005

        public init() {}
    }

    public struct Frame: Sendable, Equatable {
        /// Center of the analysis window, in seconds.
        public var time: Double
        /// Estimated F0 in Hz, or nil when the frame is unvoiced. Never a
        /// placeholder value: callers must handle nil.
        public var frequency: Double?
        /// CMND value at the chosen lag: 0 is perfectly periodic, near 1 is noise.
        public var aperiodicity: Float
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
    }

    public func track(_ audio: MonoAudio) -> [Frame] {
        let rate = audio.sampleRate
        let minLag = max(2, Int((rate / configuration.maximumFrequency).rounded(.down)))
        let maxLag = Int((rate / configuration.minimumFrequency).rounded(.up))
        // Window must hold two periods of the lowest pitch (paper, section IV).
        let window = maxLag
        let hop = max(1, Int((configuration.hopSeconds * rate).rounded()))
        let span = window + maxLag + 1
        guard audio.samples.count >= span else { return [] }

        var difference = [Float](repeating: 0, count: maxLag + 2)
        var frames: [Frame] = []
        frames.reserveCapacity((audio.samples.count - span) / hop + 1)

        audio.samples.withUnsafeBufferPointer { x in
            var start = 0
            while start + span <= x.count {
                computeDifference(x, start: start, window: window, maxLag: maxLag + 1, into: &difference)
                cumulativeMeanNormalize(&difference, upTo: maxLag + 1)
                let pick = chooseLag(difference, minLag: minLag, maxLag: maxLag)
                let time = (Double(start) + Double(window) / 2) / rate
                if let pick {
                    let lag = parabolicLag(difference, at: pick.lag)
                    frames.append(Frame(time: time, frequency: rate / lag, aperiodicity: pick.value))
                } else {
                    let floor = difference[minLag...maxLag].min() ?? 1
                    frames.append(Frame(time: time, frequency: nil, aperiodicity: floor))
                }
                start += hop
            }
        }
        return frames
    }

    // Step 2: d(tau) = sum_j (x_j - x_{j+tau})^2 over the window.
    private func computeDifference(
        _ x: UnsafeBufferPointer<Float>, start: Int, window: Int, maxLag: Int, into d: inout [Float]
    ) {
        d[0] = 0
        for tau in 1...maxLag {
            var sum: Float = 0
            for j in start..<(start + window) {
                let delta = x[j] - x[j + tau]
                sum += delta * delta
            }
            d[tau] = sum
        }
    }

    // Step 3: d'(tau) = d(tau) / ((1/tau) * sum_{j=1..tau} d(j)), d'(0) = 1.
    private func cumulativeMeanNormalize(_ d: inout [Float], upTo maxLag: Int) {
        d[0] = 1
        var running: Float = 0
        for tau in 1...maxLag {
            running += d[tau]
            d[tau] = running > 0 ? d[tau] * Float(tau) / running : 1
        }
    }

    // Step 4: first lag whose CMND dips under the threshold, walked down to the
    // bottom of that dip. Falls back to the global minimum if it is still low.
    private func chooseLag(_ d: [Float], minLag: Int, maxLag: Int) -> (lag: Int, value: Float)? {
        var tau = minLag
        while tau <= maxLag {
            if d[tau] < configuration.threshold {
                while tau + 1 <= maxLag && d[tau + 1] < d[tau] { tau += 1 }
                return (tau, d[tau])
            }
            tau += 1
        }
        var best = minLag
        for t in minLag...maxLag where d[t] < d[best] { best = t }
        return d[best] < configuration.unvoicedCeiling ? (best, d[best]) : nil
    }

    // Step 5: refine to sub-sample precision with a parabola through the
    // chosen lag and its neighbours.
    private func parabolicLag(_ d: [Float], at tau: Int) -> Double {
        let left = Double(d[tau - 1]), center = Double(d[tau]), right = Double(d[tau + 1])
        let denominator = left - 2 * center + right
        guard denominator != 0 else { return Double(tau) }
        let offset = 0.5 * (left - right) / denominator
        return Double(tau) + max(-1, min(1, offset))
    }
}
