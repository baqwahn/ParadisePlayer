import AVFoundation
import Accelerate

/// Ergebnis der Lautheitsmessung, wird pro Track zwischengespeichert.
nonisolated struct LoudnessResult: Codable, Sendable {
    /// Integrierte Lautheit nach ITU-R BS.1770 / EBU R 128, in LUFS.
    var integratedLUFS: Double
    /// True Peak (4-fach überabgetastet), in dBTP.
    var truePeakDB: Double
    /// Short-Term-Lautheit (3-s-Fenster) über die Laufzeit, in LUFS, gleichmäßig verteilt.
    var shortTerm: [Float] = []
    /// Höchster True Peak je Abschnitt (gleiche Einteilung wie `shortTerm`), in dBTP.
    var peaks: [Float] = []
}

/// Lautheitsmessung nach ITU-R BS.1770-4 (EBU R 128):
/// K-Filter -> Blöcke à 400 ms mit 75 % Überlappung -> absolutes Gate (-70 LUFS)
/// -> relatives Gate (-10 LU) -> integrierte Lautheit.
/// Zusätzlich Short-Term-Lautheit (3 s) als Verlauf und True Peak je Abschnitt.
nonisolated enum LoudnessAnalyzer {
    /// Anzahl Punkte für Verlauf und Peak-Markierungen.
    static let curvePoints = 600
    static let version = 1

    static func loadOrAnalyze(url: URL, cacheKey: String) throws -> LoudnessResult? {
        if let hit = cached(key: cacheKey) { return hit }
        guard let result = try analyze(url: url) else { return nil }
        save(result, key: cacheKey)
        return result
    }

    static func analyze(url: URL) throws -> LoudnessResult? {
        let file = try AVAudioFile(forReading: url)
        let chunk: AVAudioFrameCount = 65_536
        guard file.length > 0,
              let builder = LoudnessBuilder(format: file.processingFormat, chunk: Int(chunk)),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { return nil }
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0 else { break }
            builder.process(buffer)
        }
        return builder.finish()
    }

    // MARK: Zwischenspeicher

    static func cacheFileURL(for key: String) -> URL {
        let dir = URL.cachesDirectory.appending(path: "Loudness", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "\(key)-v\(version).json")
    }

    static func cached(key: String) -> LoudnessResult? {
        guard let data = try? Data(contentsOf: cacheFileURL(for: key)) else { return nil }
        return try? JSONDecoder().decode(LoudnessResult.self, from: data)
    }

    static func save(_ result: LoudnessResult, key: String) {
        if let data = try? JSONEncoder().encode(result) {
            try? data.write(to: cacheFileURL(for: key), options: .atomic)
        }
    }

    static func toDB(_ amplitude: Float) -> Double {
        amplitude > 0 ? 20 * log10(Double(amplitude)) : -120
    }

    /// Koeffizienten (b0, b1, b2, a1, a2) für beide Stufen, wie in BS.1770 / libebur128.
    static func kWeightingCoefficients(sampleRate fs: Double) -> [Double] {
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
    private var phases: [[Float]] = []
    private var history: [[Float]]

    init(channels: Int) {
        let length = factor * tapsPerPhase
        // Mitte auf ganzzahliger Position, damit Phase 0 die Original-Samples trifft
        let center = Double(length / 2)
        var h = [Double](repeating: 0, count: length)
        for n in 0..<length {
            let x = (Double(n) - center) / Double(factor)
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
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

    /// Gibt je Sample den höchsten Betrag aus allen Zwischenwerten zurück.
    func process(_ input: UnsafePointer<Float>, count n: Int, channel c: Int) -> [Float] {
        guard n > 0 else { return [] }
        let padded = history[c] + Array(UnsafeBufferPointer(start: input, count: n))
        var output = [Float](repeating: 0, count: n)
        var result = [Float](repeating: 0, count: n)
        for phase in phases {
            padded.withUnsafeBufferPointer { src in
                phase.withUnsafeBufferPointer { filter in
                    vDSP_conv(src.baseAddress!, 1, filter.baseAddress!, 1, &output, 1,
                              vDSP_Length(n), vDSP_Length(tapsPerPhase))
                }
            }
            result.withUnsafeMutableBufferPointer { r in
                vDSP_vmaxmg(r.baseAddress!, 1, output, 1, r.baseAddress!, 1, vDSP_Length(n))
            }
        }
        // Original-Samples ebenfalls berücksichtigen (Sample-Peak als Untergrenze)
        result.withUnsafeMutableBufferPointer { r in
            vDSP_vmaxmg(r.baseAddress!, 1, input, 1, r.baseAddress!, 1, vDSP_Length(n))
        }
        history[c] = Array(padded.suffix(tapsPerPhase - 1))
        return result
    }
}

// MARK: - Lautheits-Baustein

/// Misst Lautheit (BS.1770), Short-Term-Verlauf und True Peak blockweise,
/// damit derselbe Lesedurchgang auch die Wellenform berechnen kann.
nonisolated final class LoudnessBuilder {
    private let channels: Int
    private let setup: vDSP_biquad_Setup
    private var delays: [[Float]]
    private let interpolator: TruePeakInterpolator
    private let subBlockFrames: Int
    private var subBlockSums: [Double] = []
    private var subBlockPeaks: [Float] = []
    private var currentSum = 0.0
    private var currentPeak: Float = 0
    private var currentCount = 0
    private var filtered: [Float]

    init?(format: AVAudioFormat, chunk: Int) {
        channels = Int(format.channelCount)
        guard channels > 0,
              let s = vDSP_biquad_CreateSetup(LoudnessAnalyzer.kWeightingCoefficients(sampleRate: format.sampleRate), 2)
        else { return nil }
        setup = s
        delays = [[Float]](repeating: [Float](repeating: 0, count: 6), count: channels)
        interpolator = TruePeakInterpolator(channels: channels)
        // Teilblöcke à 100 ms
        subBlockFrames = max(1, Int((format.sampleRate * 0.1).rounded()))
        filtered = [Float](repeating: 0, count: chunk)
    }

    deinit { vDSP_biquad_DestroySetup(setup) }

    func process(_ buffer: AVAudioPCMBuffer) {
        let n = min(Int(buffer.frameLength), filtered.count)
        guard n > 0, let data = buffer.floatChannelData else { return }
        let len = vDSP_Length(n)
        var squares = [Float](repeating: 0, count: n)
        var framePeaks = [Float](repeating: 0, count: n)
        for c in 0..<channels {
            let input = data[c]
            // True Peak je Sample (Maximum aus Original und Zwischenwerten)
            let tp = interpolator.process(input, count: n, channel: c)
            framePeaks.withUnsafeMutableBufferPointer { fp in
                vDSP_vmax(fp.baseAddress!, 1, tp, 1, fp.baseAddress!, 1, len)
            }
            // K-Filter, quadrieren und gewichtet aufsummieren
            var weight: Float = (channels > 3 && c >= 3) ? 1.41 : 1
            filtered.withUnsafeMutableBufferPointer { out in
                let o = out.baseAddress!
                vDSP_biquad(setup, &delays[c], input, 1, o, 1, len)
                vDSP_vsq(o, 1, o, 1, len)
                squares.withUnsafeMutableBufferPointer { sq in
                    let s = sq.baseAddress!
                    vDSP_vsma(o, 1, &weight, s, 1, s, 1, len)
                }
            }
        }

        var i = 0
        while i < n {
            let take = min(subBlockFrames - currentCount, n - i)
            var segSum: Float = 0
            var segPeak: Float = 0
            squares.withUnsafeBufferPointer { vDSP_sve($0.baseAddress! + i, 1, &segSum, vDSP_Length(take)) }
            framePeaks.withUnsafeBufferPointer { vDSP_maxv($0.baseAddress! + i, 1, &segPeak, vDSP_Length(take)) }
            currentSum += Double(segSum)
            currentPeak = max(currentPeak, segPeak)
            currentCount += take
            i += take
            if currentCount == subBlockFrames {
                subBlockSums.append(currentSum)
                subBlockPeaks.append(currentPeak)
                currentSum = 0
                currentPeak = 0
                currentCount = 0
            }
        }
    }

    func finish() -> LoudnessResult? {
        guard subBlockSums.count >= 4 else { return nil }
        let subFrames = Double(subBlockFrames)
        func lufs(_ power: Double) -> Double { power > 0 ? -0.691 + 10 * log10(power) : -120 }

        // Integrierte Lautheit: Blöcke à 400 ms (4 Teilblöcke), Schritt 100 ms
        var blockPowers: [Double] = []
        blockPowers.reserveCapacity(subBlockSums.count - 3)
        for k in 0...(subBlockSums.count - 4) {
            let sum = subBlockSums[k] + subBlockSums[k + 1] + subBlockSums[k + 2] + subBlockSums[k + 3]
            blockPowers.append(sum / (subFrames * 4))
        }
        let absGated = blockPowers.filter { lufs($0) > -70 }
        var integrated = -70.0
        if !absGated.isEmpty {
            let relativeThreshold = lufs(absGated.reduce(0, +) / Double(absGated.count)) - 10
            let relGated = absGated.filter { lufs($0) > relativeThreshold }
            if !relGated.isEmpty { integrated = lufs(relGated.reduce(0, +) / Double(relGated.count)) }
        }

        // Short-Term-Lautheit: gleitendes 3-s-Fenster (30 Teilblöcke)
        let window = 30
        var shortTermFull = [Float](repeating: -70, count: subBlockSums.count)
        var running = 0.0
        for k in 0..<subBlockSums.count {
            running += subBlockSums[k]
            if k >= window { running -= subBlockSums[k - window] }
            let blocks = Double(min(k + 1, window))
            shortTermFull[k] = Float(max(-70, lufs(running / (subFrames * blocks))))
        }

        // Auf feste Punktzahl verdichten: Lautheit gemittelt, Peaks als Maximum
        let points = min(LoudnessAnalyzer.curvePoints, subBlockSums.count)
        var shortTerm = [Float](repeating: -70, count: points)
        var peaksDB = [Float](repeating: -120, count: points)
        for p in 0..<points {
            let start = p * subBlockSums.count / points
            let end = max(start + 1, (p + 1) * subBlockSums.count / points)
            let slice = shortTermFull[start..<end]
            shortTerm[p] = slice.reduce(0, +) / Float(slice.count)
            let peak = subBlockPeaks[start..<end].max() ?? 0
            peaksDB[p] = Float(LoudnessAnalyzer.toDB(peak))
        }

        let overallPeak = subBlockPeaks.max() ?? 0
        return LoudnessResult(
            integratedLUFS: integrated,
            truePeakDB: LoudnessAnalyzer.toDB(overallPeak),
            shortTerm: shortTerm,
            peaks: peaksDB
        )
    }
}

