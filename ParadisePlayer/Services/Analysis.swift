import AVFoundation
import Accelerate
import CryptoKit

// MARK: - Wellenform

nonisolated struct Waveform: Codable, Sendable {
    /// Spitzenpegel pro Abschnitt, 0...1 (1 = 0 dBFS). Nicht normalisiert,
    /// damit leise Masterings und Clipping sichtbar bleiben.
    var peaks: [Float]
    /// RMS pro Abschnitt, 0...1, für die "Dichte" der Wellenform.
    var rms: [Float]
    /// RMS je Frequenzband (Bass < 200 Hz, Mitten, Höhen > 2,5 kHz), 0...1.
    var low: [Float]? = nil
    var mid: [Float]? = nil
    var high: [Float]? = nil
}

nonisolated enum WaveformGenerator {
    static let bucketCount = 8_000
    /// Erhöhen, wenn sich das Format ändert, damit alte Caches neu berechnet werden.
    static let version = 3

    static func cacheKey(id: String, size: Int64?) -> String {
        let digest = SHA256.hash(data: Data("\(id)|\(size ?? 0)|v\(version)".utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Übersicht und Detail-Wellenform aus dem Zwischenspeicher oder neu berechnet (ein Durchlauf).
    static func loadOrGenerate(url: URL, cacheKey: String) throws -> (Waveform, DetailWaveform?) {
        if let data = try? Data(contentsOf: cacheFileURL(for: cacheKey)),
           let cached = try? JSONDecoder().decode(Waveform.self, from: data),
           let detail = DetailWaveform.load(key: cacheKey) {
            return (cached, detail)
        }
        let (waveform, detail) = try generate(url: url)
        save(waveform, detail, key: cacheKey)
        return (waveform, detail.count > 0 ? detail : nil)
    }

    static func generate(url: URL) throws -> (Waveform, DetailWaveform) {
        let file = try AVAudioFile(forReading: url)
        let empty = Waveform(peaks: [], rms: [])
        let chunk: AVAudioFrameCount = 65_536
        guard file.length > 0,
              let builder = WaveformBuilder(format: file.processingFormat, totalFrames: file.length, chunk: Int(chunk)),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { return (empty, .empty) }
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0 else { break }
            builder.process(buffer)
        }
        return builder.finish()
    }

    // MARK: Zwischenspeicher

    static func cacheFileURL(for key: String) -> URL {
        let dir = URL.cachesDirectory.appending(path: "Waveforms", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: key + ".json")
    }

    /// Liegt für diesen Track schon eine vollständige Wellenform im Zwischenspeicher?
    static func isCached(key: String) -> Bool {
        FileManager.default.fileExists(atPath: cacheFileURL(for: key).path(percentEncoded: false))
            && FileManager.default.fileExists(atPath: DetailWaveform.cacheURL(for: key).path(percentEncoded: false))
    }

    static func save(_ waveform: Waveform, _ detail: DetailWaveform, key: String) {
        if let data = try? JSONEncoder().encode(waveform) {
            try? data.write(to: cacheFileURL(for: key), options: .atomic)
        }
        if detail.count > 0 { detail.save(key: key) }
    }

    enum FilterType { case lowPass, highPass }

    /// Biquad-Koeffizienten (b0, b1, b2, a1, a2) nach RBJ-Cookbook, Q = 0,707.
    static func biquad(_ type: FilterType, frequency: Double, sampleRate: Double) -> [Double] {
        let w0 = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2 * 0.7071)
        let cosw = cos(w0)
        let a0 = 1 + alpha
        switch type {
        case .lowPass:
            let b1 = (1 - cosw) / a0
            return [b1 / 2, b1, b1 / 2, -2 * cosw / a0, (1 - alpha) / a0]
        case .highPass:
            let b1 = -(1 + cosw) / a0
            return [-b1 / 2, b1, -b1 / 2, -2 * cosw / a0, (1 - alpha) / a0]
        }
    }
}

// MARK: - BPM

/// Tempoerkennung für elektronische Musik mit geradem Beat.
/// Vorgehen: Bassdrum-Energie (Tiefpass ~150 Hz) -> Anstiege (Onsets)
/// -> Autokorrelation -> Kammfilter über 8 Vielfache für Genauigkeit im Zehntelbereich.
/// Der Suchbereich umfasst genau eine Oktave (z. B. 80–160 BPM), damit es
/// keine Halb-/Doppelt-Fehler gibt.
nonisolated enum BPMDetector {
    static func detect(url: URL, minBPM: Double) throws -> Double? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let total = file.length
        let analysisSeconds = 90.0

        // Bei längeren Tracks das Intro überspringen
        let start: AVAudioFramePosition = total > AVAudioFramePosition(sampleRate * (analysisSeconds + 60))
            ? AVAudioFramePosition(sampleRate * 45) : 0
        let length = min(total - start, AVAudioFramePosition(sampleRate * analysisSeconds))
        guard length > AVAudioFramePosition(sampleRate * 8) else { return nil }
        file.framePosition = start

        let hop = max(64, Int((sampleRate / 172).rounded()))
        let fps = sampleRate / Double(hop)
        let alpha = Float(1 - exp(-2 * Double.pi * 150 / sampleRate))
        let channels = Int(format.channelCount)

        var lp1: Float = 0, lp2: Float = 0
        var accLow: Float = 0, accFull: Float = 0, accCount = 0
        var lowEnergy: [Float] = []
        var fullEnergy: [Float] = []
        lowEnergy.reserveCapacity(Int(length) / hop + 1)
        fullEnergy.reserveCapacity(Int(length) / hop + 1)

        let chunk: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        var remaining = length

        while remaining > 0 {
            let toRead = AVAudioFrameCount(min(AVAudioFramePosition(chunk), remaining))
            try file.read(into: buffer, frameCount: toRead)
            let n = Int(buffer.frameLength)
            guard n > 0, let data = buffer.floatChannelData else { break }
            for i in 0..<n {
                var x: Float = 0
                for c in 0..<channels { x += data[c][i] }
                x /= Float(channels)
                lp1 += alpha * (x - lp1)
                lp2 += alpha * (lp1 - lp2)
                accLow += lp2 * lp2
                accFull += x * x
                accCount += 1
                if accCount == hop {
                    lowEnergy.append(accLow)
                    fullEnergy.append(accFull)
                    accLow = 0; accFull = 0; accCount = 0
                }
            }
            remaining -= AVAudioFramePosition(n)
        }

        // Onset-Kurve: Bassdrum stark gewichtet, Gesamtsignal leicht dazu
        let low = onsetCurve(lowEnergy)
        let full = onsetCurve(fullEnergy)
        var onset = zip(low, full).map { $0 + 0.3 * $1 }
        guard onset.count > 64 else { return nil }

        // leicht glätten, Mittelwert abziehen
        var smoothed = onset
        for i in 1..<(onset.count - 1) {
            smoothed[i] = 0.25 * onset[i - 1] + 0.5 * onset[i] + 0.25 * onset[i + 1]
        }
        let mean = smoothed.reduce(0, +) / Float(smoothed.count)
        onset = smoothed.map { $0 - mean }

        let maxBPM = minBPM * 2
        let lagMin = 60 * fps / maxBPM
        let lagMax = 60 * fps / minBPM
        let multiples = 8
        let maxLag = Int(lagMax * Double(multiples)) + 2
        let n = onset.count
        guard n > maxLag + 16 else { return nil }

        // Autokorrelation
        var acf = [Float](repeating: 0, count: maxLag + 1)
        onset.withUnsafeBufferPointer { p in
            guard let base = p.baseAddress else { return }
            for lag in 1...maxLag {
                var r: Float = 0
                vDSP_dotpr(base, 1, base + lag, 1, &r, vDSP_Length(n - lag))
                acf[lag] = r / Float(n - lag)
            }
        }

        func acfAt(_ x: Double) -> Float {
            let i = Int(x)
            guard i >= 0, i + 1 <= maxLag else { return 0 }
            let f = Float(x - Double(i))
            return acf[i] * (1 - f) + acf[i + 1] * f
        }

        func score(_ period: Double) -> Float {
            var s: Float = 0
            for k in 1...multiples { s += acfAt(period * Double(k)) }
            return s
        }

        // Grobsuche, dann Feinsuche
        var best = lagMin
        var bestScore = -Float.infinity
        var p = lagMin
        while p <= lagMax {
            let s = score(p)
            if s > bestScore { bestScore = s; best = p }
            p += 0.05
        }
        var fine = best - 0.1
        while fine <= best + 0.1 {
            let s = score(fine)
            if s > bestScore { bestScore = s; best = fine }
            fine += 0.005
        }
        guard bestScore > 0 else { return nil }

        let bpm = 60 * fps / best
        // Elektronische Tracks haben fast immer ganzzahlige BPM
        if abs(bpm - bpm.rounded()) < 0.15 { return bpm.rounded() }
        return (bpm * 10).rounded() / 10
    }

    private static func onsetCurve(_ energy: [Float]) -> [Float] {
        guard energy.count > 1 else { return energy }
        let compressed = energy.map { log1p($0 * 100) }
        var onset = [Float](repeating: 0, count: energy.count)
        for i in 1..<energy.count {
            onset[i] = max(0, compressed[i] - compressed[i - 1])
        }
        let peak = onset.max() ?? 1
        return peak > 0 ? onset.map { $0 / peak } : onset
    }
}

// MARK: - Wellenform-Baustein

/// Berechnet Übersicht (8000 Balken, 3 Bänder) und Detail-Wellenform (150 Punkte/s)
/// blockweise. So kann derselbe Lesedurchgang gleichzeitig die Lautheit messen.
nonisolated final class WaveformBuilder {
    private let buckets = WaveformGenerator.bucketCount
    private let channels: Int
    private let total: AVAudioFramePosition
    private let framesPerBucket: Double
    private let detailFrames: Int
    private let lowSetup: vDSP_biquad_Setup
    private let highSetup: vDSP_biquad_Setup
    private var lowDelay = [Float](repeating: 0, count: 6)
    private var highDelay = [Float](repeating: 0, count: 6)

    private var mono: [Float]
    private var lowSig: [Float]
    private var highSig: [Float]

    private var peaks: [Float]
    private var sumSquares: [Float]
    private var lowSquares: [Float]
    private var highSquares: [Float]
    private var monoSquares: [Float]
    private var counts: [Int]
    private var position: AVAudioFramePosition = 0

    private var detailPeak: [Float] = [], detailLow: [Float] = [], detailMid: [Float] = [], detailHigh: [Float] = []
    private var dPeak: Float = 0, dMono: Float = 0, dLow: Float = 0, dHigh: Float = 0
    private var dCount = 0

    init?(format: AVAudioFormat, totalFrames: AVAudioFramePosition, chunk: Int) {
        guard totalFrames > 0 else { return nil }
        let sampleRate = format.sampleRate
        channels = Int(format.channelCount)
        total = totalFrames
        framesPerBucket = max(1, Double(totalFrames) / Double(WaveformGenerator.bucketCount))
        detailFrames = max(1, Int((sampleRate / DetailWaveform.pointsPerSecond).rounded()))

        // Bandfilter auf dem Mono-Signal: Tiefpass 200 Hz und Hochpass 2,5 kHz, je 4. Ordnung
        let lowCoeffs = WaveformGenerator.biquad(.lowPass, frequency: 200, sampleRate: sampleRate)
        let highCoeffs = WaveformGenerator.biquad(.highPass, frequency: 2_500, sampleRate: sampleRate)
        guard let low = vDSP_biquad_CreateSetup(lowCoeffs + lowCoeffs, 2) else { return nil }
        guard let high = vDSP_biquad_CreateSetup(highCoeffs + highCoeffs, 2) else {
            vDSP_biquad_DestroySetup(low)
            return nil
        }
        lowSetup = low
        highSetup = high

        mono = [Float](repeating: 0, count: chunk)
        lowSig = [Float](repeating: 0, count: chunk)
        highSig = [Float](repeating: 0, count: chunk)
        let b = WaveformGenerator.bucketCount
        peaks = [Float](repeating: 0, count: b)
        sumSquares = [Float](repeating: 0, count: b)
        lowSquares = [Float](repeating: 0, count: b)
        highSquares = [Float](repeating: 0, count: b)
        monoSquares = [Float](repeating: 0, count: b)
        counts = [Int](repeating: 0, count: b)

        let expected = Int(Double(totalFrames) / Double(detailFrames)) + 2
        detailPeak.reserveCapacity(expected); detailLow.reserveCapacity(expected)
        detailMid.reserveCapacity(expected); detailHigh.reserveCapacity(expected)
    }

    deinit {
        vDSP_biquad_DestroySetup(lowSetup)
        vDSP_biquad_DestroySetup(highSetup)
    }

    private func appendDetail() {
        let n = Float(max(1, dCount))
        let monoRMS = sqrt(dMono / n), lowRMS = sqrt(dLow / n), highRMS = sqrt(dHigh / n)
        detailPeak.append(min(1, dPeak))
        detailLow.append(min(1, lowRMS))
        detailHigh.append(min(1, highRMS))
        detailMid.append(min(1, sqrt(max(0, monoRMS * monoRMS - lowRMS * lowRMS - highRMS * highRMS))))
        dPeak = 0; dMono = 0; dLow = 0; dHigh = 0; dCount = 0
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        let n = min(Int(buffer.frameLength), mono.count)
        guard n > 0, let data = buffer.floatChannelData else { return }
        let channels = self.channels

        // Mono-Mix und Bandsignale für den ganzen Block
        mono.withUnsafeMutableBufferPointer { m in
            guard let out = m.baseAddress else { return }
            out.update(from: data[0], count: n)
            if channels > 1 {
                for c in 1..<channels { vDSP_vadd(out, 1, data[c], 1, out, 1, vDSP_Length(n)) }
                var scale = 1 / Float(channels)
                vDSP_vsmul(out, 1, &scale, out, 1, vDSP_Length(n))
            }
        }
        mono.withUnsafeBufferPointer { m in
            lowSig.withUnsafeMutableBufferPointer { l in
                vDSP_biquad(lowSetup, &lowDelay, m.baseAddress!, 1, l.baseAddress!, 1, vDSP_Length(n))
            }
            highSig.withUnsafeMutableBufferPointer { h in
                vDSP_biquad(highSetup, &highDelay, m.baseAddress!, 1, h.baseAddress!, 1, vDSP_Length(n))
            }
        }

        // Detail-Punkte
        var j = 0
        while j < n {
            let take = min(detailFrames - dCount, n - j)
            let len = vDSP_Length(take)
            var v: Float = 0
            for c in 0..<channels {
                vDSP_maxmgv(data[c] + j, 1, &v, len)
                dPeak = max(dPeak, v)
            }
            mono.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + j, 1, &v, len) }
            dMono += v
            lowSig.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + j, 1, &v, len) }
            dLow += v
            highSig.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + j, 1, &v, len) }
            dHigh += v
            dCount += take
            j += take
            if dCount == detailFrames { appendDetail() }
        }

        // Übersicht (Balken)
        var i = 0
        while i < n {
            let globalFrame = position + AVAudioFramePosition(i)
            let bucket = min(buckets - 1, Int(Double(globalFrame) / framesPerBucket))
            let length: Int
            if bucket == buckets - 1 {
                length = n - i
            } else {
                let bucketEnd = AVAudioFramePosition(Double(bucket + 1) * framesPerBucket)
                length = max(1, min(n - i, Int(bucketEnd - globalFrame)))
            }
            let len = vDSP_Length(length)
            for c in 0..<channels {
                let p = data[c] + i
                var peak: Float = 0
                var squares: Float = 0
                vDSP_maxmgv(p, 1, &peak, len)
                vDSP_svesq(p, 1, &squares, len)
                peaks[bucket] = max(peaks[bucket], peak)
                sumSquares[bucket] += squares / Float(channels)
            }
            var sq: Float = 0
            mono.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + i, 1, &sq, len) }
            monoSquares[bucket] += sq
            lowSig.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + i, 1, &sq, len) }
            lowSquares[bucket] += sq
            highSig.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + i, 1, &sq, len) }
            highSquares[bucket] += sq
            counts[bucket] += length
            i += length
        }
        position += AVAudioFramePosition(n)
    }

    func finish() -> (Waveform, DetailWaveform) {
        if dCount > 0 { appendDetail() }
        let counts = self.counts
        let buckets = self.buckets
        func rms(_ squares: [Float]) -> [Float] {
            (0..<buckets).map { counts[$0] > 0 ? min(1, sqrt(squares[$0] / Float(counts[$0]))) : 0 }
        }
        let low = rms(lowSquares)
        let high = rms(highSquares)
        let monoRMS = rms(monoSquares)
        // Mitten = was nach Abzug von Bass und Höhen an Energie übrig bleibt
        let mid = (0..<buckets).map { b in
            sqrt(max(0, monoRMS[b] * monoRMS[b] - low[b] * low[b] - high[b] * high[b]))
        }
        let overview = Waveform(
            peaks: peaks.map { min($0, 1) },
            rms: rms(sumSquares),
            low: low, mid: mid, high: high
        )
        let detail = DetailWaveform(
            peaks: DetailWaveform.quantize(detailPeak),
            low: DetailWaveform.quantize(detailLow),
            mid: DetailWaveform.quantize(detailMid),
            high: DetailWaveform.quantize(detailHigh)
        )
        return (overview, detail)
    }
}

