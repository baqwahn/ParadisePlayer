import AVFoundation
import Accelerate

/// Ergebnis der Lautheitsmessung.
nonisolated struct LoudnessResult: Sendable {
    /// Integrierte Lautheit nach ITU-R BS.1770 / EBU R 128, in LUFS.
    var integratedLUFS: Double
    /// True Peak (4-fach überabgetastet), in dBTP.
    var truePeakDB: Double
}

/// Lautheitsmessung nach ITU-R BS.1770-4 (EBU R 128):
/// K-Filter -> Blöcke à 400 ms mit 75 % Überlappung -> absolutes Gate (-70 LUFS)
/// -> relatives Gate (-10 LU) -> integrierte Lautheit.
/// True Peak über 4-fache Überabtastung mit gefenstertem Sinc-Filter.
nonisolated enum LoudnessAnalyzer {

    static func analyze(url: URL) throws -> LoudnessResult? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let channels = Int(format.channelCount)
        guard file.length > 0, channels > 0 else { return nil }

        // K-Filter: zwei Biquads (Höhenanhebung + Hochpass), Koeffizienten passend zur Samplerate
        let coefficients = kWeightingCoefficients(sampleRate: sampleRate)
        guard let setup = vDSP_biquad_CreateSetup(coefficients, 2) else { return nil }
        defer { vDSP_biquad_DestroySetup(setup) }
        var delays = [[Float]](repeating: [Float](repeating: 0, count: 2 * 2 + 2), count: channels)

        // True-Peak-Interpolator
        let interpolator = TruePeakInterpolator(channels: channels)

        // Teilblöcke à 100 ms: Summe der gefilterten Quadrate je Kanal
        let subBlockFrames = max(1, Int((sampleRate * 0.1).rounded()))
        var subBlockSums: [Double] = []          // Summe über alle Kanäle (Gewicht 1 für L/R/C)
        var currentSum = 0.0
        var currentCount = 0

        let chunk: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        var filtered = [Float](repeating: 0, count: Int(chunk))
        var samplePeak: Float = 0

        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            let n = Int(buffer.frameLength)
            guard n > 0, let data = buffer.floatChannelData else { break }

            // Pro Kanal filtern und True Peak messen
            var squares = [Double](repeating: 0, count: n)
            for c in 0..<channels {
                let input = data[c]
                var peak: Float = 0
                vDSP_maxmgv(input, 1, &peak, vDSP_Length(n))
                samplePeak = max(samplePeak, peak)
                interpolator.process(input, count: n, channel: c)

                filtered.withUnsafeMutableBufferPointer { out in
                    vDSP_biquad(setup, &delays[c], input, 1, out.baseAddress!, 1, vDSP_Length(n))
                    // Kanäle 4/5 (Surround) würden mit 1,41 gewichtet; für Stereo/Mono immer 1
                    let weight: Double = (channels > 3 && c >= 3) ? 1.41 : 1
                    for i in 0..<n {
                        let v = Double(out[i])
                        squares[i] += weight * v * v
                    }
                }
            }

            // In 100-ms-Teilblöcke aufsummieren
            var i = 0
            while i < n {
                let take = min(subBlockFrames - currentCount, n - i)
                for j in i..<(i + take) { currentSum += squares[j] }
                currentCount += take
                i += take
                if currentCount == subBlockFrames {
                    subBlockSums.append(currentSum)
                    currentSum = 0
                    currentCount = 0
                }
            }
        }

        // Blöcke à 400 ms = 4 Teilblöcke, Schrittweite 100 ms
        guard subBlockSums.count >= 4 else { return nil }
        let blockFrames = Double(subBlockFrames * 4)
        var blockPowers: [Double] = []
        blockPowers.reserveCapacity(subBlockSums.count - 3)
        for k in 0...(subBlockSums.count - 4) {
            let sum = subBlockSums[k] + subBlockSums[k + 1] + subBlockSums[k + 2] + subBlockSums[k + 3]
            blockPowers.append(sum / blockFrames)
        }

        func lufs(_ power: Double) -> Double { -0.691 + 10 * log10(power) }

        // Absolutes Gate
        let absGated = blockPowers.filter { $0 > 0 && lufs($0) > -70 }
        guard !absGated.isEmpty else {
            return LoudnessResult(integratedLUFS: -70, truePeakDB: toDB(max(samplePeak, interpolator.peak)))
        }
        // Relatives Gate
        let relativeThreshold = lufs(absGated.reduce(0, +) / Double(absGated.count)) - 10
        let relGated = absGated.filter { lufs($0) > relativeThreshold }
        let integrated = relGated.isEmpty ? -70 : lufs(relGated.reduce(0, +) / Double(relGated.count))

        return LoudnessResult(
            integratedLUFS: integrated,
            truePeakDB: toDB(max(samplePeak, interpolator.peak))
        )
    }

    private static func toDB(_ amplitude: Float) -> Double {
        amplitude > 0 ? 20 * log10(Double(amplitude)) : -120
    }

    /// Koeffizienten (b0, b1, b2, a1, a2) für beide Stufen, wie in BS.1770 / libebur128.
    private static func kWeightingCoefficients(sampleRate fs: Double) -> [Double] {
        // Stufe 1: Höhenanhebung (Kopf-Modell)
        let f0 = 1681.974450955533, gain = 3.999843853973347, q = 0.7071752369554196
        var k = tan(Double.pi * f0 / fs)
        let vh = pow(10, gain / 20)
        let vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        let s1 = [
            (vh + vb * k / q + k * k) / a0,
            2 * (k * k - vh) / a0,
            (vh - vb * k / q + k * k) / a0,
            2 * (k * k - 1) / a0,
            (1 - k / q + k * k) / a0,
        ]
        // Stufe 2: Hochpass (RLB)
        let f1 = 38.13547087602444, q1 = 0.5003270373238773
        k = tan(Double.pi * f1 / fs)
        a0 = 1 + k / q1 + k * k
        let s2 = [1.0, -2.0, 1.0, 2 * (k * k - 1) / a0, (1 - k / q1 + k * k) / a0]
        return s1 + s2
    }
}

/// 4-fache Überabtastung (Polyphasen-FIR, 12 Taps je Phase) zur True-Peak-Messung.
nonisolated final class TruePeakInterpolator {
    private let factor = 4
    private let tapsPerPhase = 12
    private var phases: [[Float]] = []        // je Phase umgekehrte Koeffizienten (für vDSP_conv als Korrelation)
    private var history: [[Float]]            // letzte (taps-1) Samples je Kanal
    private(set) var peak: Float = 0

    init(channels: Int) {
        let length = factor * tapsPerPhase
        // Mitte auf ganzzahliger Position, damit Phase 0 die Original-Samples trifft
        let center = Double(length / 2)
        var h = [Double](repeating: 0, count: length)
        for n in 0..<length {
            let x = (Double(n) - center) / Double(factor)
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            // Blackman-Fenster
            let w = 0.42 - 0.5 * cos(2 * Double.pi * Double(n) / Double(length - 1))
                + 0.08 * cos(4 * Double.pi * Double(n) / Double(length - 1))
            h[n] = sinc * w
        }
        for p in 0..<factor {
            var phase = stride(from: p, to: length, by: factor).map { Float(h[$0]) }
            let sum = phase.reduce(0, +)
            if sum != 0 { phase = phase.map { $0 / sum } }
            phases.append(phase.reversed())
        }
        history = [[Float]](repeating: [Float](repeating: 0, count: tapsPerPhase - 1), count: channels)
    }

    func process(_ input: UnsafePointer<Float>, count n: Int, channel c: Int) {
        guard n > 0 else { return }
        let padded = history[c] + Array(UnsafeBufferPointer(start: input, count: n))
        var output = [Float](repeating: 0, count: n)
        for phase in phases {
            padded.withUnsafeBufferPointer { src in
                phase.withUnsafeBufferPointer { filter in
                    vDSP_conv(src.baseAddress!, 1, filter.baseAddress!, 1, &output, 1,
                              vDSP_Length(n), vDSP_Length(tapsPerPhase))
                }
            }
            var m: Float = 0
            vDSP_maxmgv(output, 1, &m, vDSP_Length(n))
            peak = max(peak, m)
        }
        history[c] = Array(padded.suffix(tapsPerPhase - 1))
    }
}
