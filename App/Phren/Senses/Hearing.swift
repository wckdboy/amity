import Accelerate
import Foundation

/// Live listening for the body: onsets (spectral flux), the tempo and phase of a beat, and sudden
/// loud sounds. Pure arithmetic over samples it is handed; it keeps only a few seconds of a
/// derived onset envelope (one number per hop), never the sound. Nothing here becomes an event.
///
/// Feed it mono float samples as they arrive; read `tempo` and the startle returned by `feed`.
struct Hearing {
    static let frameSize = 1024
    static let hop = 512

    struct Tempo: Equatable, Sendable {
        var bpm: Double
        /// Seconds from the last beat to the end of the samples fed so far.
        var sinceBeat: Double
        /// 0 (no beat) to 1 (a clear, steady one).
        var confidence: Double
    }

    let sampleRate: Double
    var frameRate: Double { sampleRate / Double(Self.hop) }

    /// The tempo, once a beat is heard; nil in speech, silence or noise without a pulse.
    private(set) var tempo: Tempo?
    /// How many hops have been analysed.
    private(set) var frames = 0

    private var pending: [Float] = []
    private let window: [Float]
    private var previous: [Float]
    private let fft: vDSP.FFT<DSPSplitComplex>?
    private var real: [Float]
    private var imag: [Float]
    private var magnitudes: [Float]

    /// Onset strength per hop (rectified flux above its running mean), the last `historySize` hops.
    private(set) var envelope: [Float]
    private var write = 0
    private let historySize: Int
    private var fluxMean: Float = 0
    private var sinceTempo = 0
    private var lastBPM: Double?
    private var steady = 0.0

    // Startle: a sudden jump in loudness above the recent level.
    private var recentPeak: Float?
    private var refractory = 0

    init(sampleRate: Double, seconds: Double = 6) {
        self.sampleRate = sampleRate
        let n = Self.frameSize
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        previous = [Float](repeating: 0, count: n / 2)
        magnitudes = [Float](repeating: 0, count: n / 2)
        real = [Float](repeating: 0, count: n / 2)
        imag = [Float](repeating: 0, count: n / 2)
        fft = vDSP.FFT(log2n: vDSP_Length(log2(Double(n))), radix: .radix2, ofType: DSPSplitComplex.self)
        historySize = max(Int(seconds * sampleRate / Double(Self.hop)), 64)
        envelope = [Float](repeating: 0, count: historySize)
    }

    /// Analyses new samples. `gated` (while Phren itself makes a sound) counts them as silence, so
    /// its own voice never reads as an onset, a beat or a startle. Returns the strength (0...1) of a
    /// sudden loud sound if one began in these samples.
    mutating func feed(_ samples: UnsafeBufferPointer<Float>, gated: Bool = false) -> Double? {
        pending.append(contentsOf: samples)
        var startle: Double?
        let n = Self.frameSize
        while pending.count >= n {
            if let s = pending.withUnsafeBufferPointer({ analyse(UnsafeBufferPointer(rebasing: $0[0..<n]), gated: gated) }) {
                startle = max(startle ?? 0, s)
            }
            pending.removeFirst(Self.hop)
        }
        return startle
    }

    /// One frame: loudness jump, spectral flux, and every half second a tempo estimate.
    private mutating func analyse(_ frame: UnsafeBufferPointer<Float>, gated: Bool) -> Double? {
        frames += 1
        var startle: Double?
        var onset: Float = 0
        if gated {
            refractory = max(refractory - 1, 0)
        } else {
            let rms = vDSP.rootMeanSquare(frame)
            let db = 20 * log10(max(rms, 1e-7))
            // The recent peak level, held and sinking about 4 dB a second: a loud song keeps it up, so
            // only a sound well above anything heard lately startles.
            let held = recentPeak ?? db
            let jump = db - held
            if refractory == 0 && jump > 15 && db > -38 {
                startle = Double(min(max((jump - 12) / 18, 0.2), 1))
                refractory = Int(0.4 * frameRate)
            }
            refractory = max(refractory - 1, 0)
            recentPeak = max(db, held - Float(4 / frameRate))
            onset = flux(frame)
        }
        envelope[write] = onset
        write = (write + 1) % historySize
        sinceTempo += 1
        if sinceTempo >= Int(frameRate / 2) {
            sinceTempo = 0
            estimateTempo()
        } else if var t = tempo {
            t.sinceBeat += Double(Self.hop) / sampleRate
            tempo = t
        }
        return startle
    }

    /// Positive change of the log-magnitude spectrum since the last frame, above its running mean.
    private mutating func flux(_ frame: UnsafeBufferPointer<Float>) -> Float {
        guard let fft else { return 0 }
        let n = Self.frameSize
        let windowed = vDSP.multiply(frame, window)
        real.withUnsafeMutableBufferPointer { re in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                windowed.withUnsafeBufferPointer { w in
                    w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                fft.forward(input: split, output: &split)
                vDSP.absolute(split, result: &magnitudes)
            }
        }
        // Log compression, so loud passages don't drown the onsets of quiet ones.
        var sum: Float = 0
        for i in 1..<(n / 2) {
            let m = log1p(magnitudes[i] * 0.5)
            let d = m - previous[i]
            if d > 0 { sum += d }
            previous[i] = m
        }
        fluxMean += (sum - fluxMean) * 0.05
        return max(sum - fluxMean * 1.1, 0)
    }

    /// Tempo by autocorrelation of the onset envelope, weighted toward a walking-pace 120 BPM;
    /// phase by the comb of past beats that best fits it.
    private mutating func estimateTempo() {
        let n = historySize
        guard frames >= n / 2 else { return }
        // Chronological copy, mean removed.
        var e = [Float](repeating: 0, count: n)
        for i in 0..<n { e[i] = envelope[(write + i) % n] }
        let mean = vDSP.mean(e)
        e = vDSP.add(-mean, e)
        let energy = vDSP.dot(e, e)
        guard energy > 1e-6 else {
            decay()
            return
        }
        let minLag = Int(frameRate * 60 / 180), maxLag = min(Int(frameRate * 60 / 60), n / 3)
        var best = 0
        var bestScore: Float = 0
        var scores = [Float](repeating: 0, count: maxLag + 2)
        for lag in max(minLag - 1, 1)...(maxLag + 1) {
            let ac = e.withUnsafeBufferPointer { b in
                vDSP.dot(UnsafeBufferPointer(rebasing: b[0..<(n - lag)]), UnsafeBufferPointer(rebasing: b[lag..<n]))
            }
            let r = ac / energy
            scores[lag] = r
            guard lag >= minLag && lag <= maxLag else { continue }
            let bpm = frameRate * 60 / Double(lag)
            let octaves = log2(bpm / 120)
            let prior = Float(exp(-0.5 * octaves * octaves / (0.55 * 0.55)))
            let s = r * prior
            if s > bestScore {
                bestScore = s
                best = lag
            }
        }
        guard best > 0, bestScore > 0.06 else {
            decay()
            return
        }
        // Parabolic refinement between neighbouring lags.
        let a = scores[best - 1], b = scores[best], c = scores[best + 1]
        let denom = a - 2 * b + c
        let shift = abs(denom) > 1e-6 ? Double(min(max(0.5 * (a - c) / denom, -0.5), 0.5)) : 0
        let lag = Double(best) + shift
        let bpm = frameRate * 60 / lag

        // Phase: the offset whose comb of beats back in time collects the most onset strength.
        let period = Int(lag.rounded())
        var bestPhase = 0
        var bestSum: Float = -1
        for phase in 0..<period {
            var sum: Float = 0
            var k = n - 1 - phase
            var weight: Float = 1
            while k >= 0 {
                sum += e[k] * weight
                weight *= 0.85
                k -= period
            }
            if sum > bestSum {
                bestSum = sum
                bestPhase = phase
            }
        }
        if let last = lastBPM, abs(bpm - last) / last < 0.04 {
            steady = min(steady + 0.25, 1)
        } else {
            steady = max(steady - 0.5, 0)
        }
        lastBPM = bpm
        let confidence = Double(min(bestScore * 2.2, 1)) * (0.4 + 0.6 * steady)
        tempo = Tempo(bpm: bpm, sinceBeat: Double(bestPhase) / frameRate, confidence: confidence)
    }

    private mutating func decay() {
        steady = max(steady - 0.34, 0)
        if var t = tempo {
            t.confidence *= 0.6
            t.sinceBeat += 0.5
            tempo = t.confidence < 0.05 ? nil : t
        }
    }
}
