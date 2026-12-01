import Foundation

/// Beatraster eines Tracks: gleichmäßige Schläge ab einem Phrasenanfang.
/// Schlag k liegt bei origin + k · period. Jeder 4. Schlag ist ein Taktanfang,
/// jeder 16. ein Phrasenanfang (4 Takte).
nonisolated struct BeatGrid: Sendable, Equatable {
    /// Sekunden pro Schlag.
    var period: Double
    /// Zeitpunkt eines Phrasenanfangs, 0 ≤ origin < 16 · period.
    var origin: Double

    var bpm: Double { 60 / period }

    func time(ofBeat k: Int) -> Double { origin + Double(k) * period }

    /// Nächster Taktanfang zu einem Zeitpunkt.
    func nearestBar(to t: Double) -> Double {
        let bar = 4 * period
        return origin + ((t - origin) / bar).rounded() * bar
    }
}

/// Bestimmt das Beatraster aus dem Bassband der Detail-Wellenform (150 Werte pro Sekunde).
///
/// 1. Einsätze der Kickdrum: Anstiege im Bassband.
/// 2. Tempo und Lage der Schläge: Das bekannte Tempo wird in kleinen Schritten (±0,5 BPM)
///    verfeinert, weil Tags oft gerundete Werte enthalten. Gesucht wird der Kamm aus
///    gleichmäßigen Schlägen, der die meisten Kick-Einsätze trifft.
/// 3. Takt- und Phrasenanfang: Erkannte Abschnitte (BEAT, BREAK, DROP …) beginnen bei
///    elektronischer Musik fast immer auf einem Phrasenanfang.
nonisolated enum BeatGridDetector {

    /// - anchors: erkannte Abschnitte; isStart = Bass setzt ein (BEAT, DROP), sonst Bass hört auf.
    static func detect(detail: DetailWaveform, bpm: Double, anchors: [(time: Double, isStart: Bool)]) -> BeatGrid? {
        let fs = DetailWaveform.pointsPerSecond
        let low = detail.low
        let n = low.count
        guard n > Int(fs * 20), (40...250).contains(bpm) else { return nil }

        // 1. Einsatz-Funktion: nur Anstiege im Bassband
        var onset = [Float](repeating: 0, count: n)
        for i in 1..<n {
            let d = Float(low[i]) - Float(low[i - 1])
            if d > 0 { onset[i] = d }
        }
        guard onset.contains(where: { $0 > 0 }) else { return nil }

        // 2. Tempo verfeinern und Lage der Schläge finden
        var bestScore: Float = -1
        var bestPeriod = 60 / bpm * fs   // in Werten (Samples der Detail-Wellenform)
        var bestPhase = 0
        onset.withUnsafeBufferPointer { o in
            var delta = -0.5
            while delta <= 0.5001 {
                let periodSamples = 60 / (bpm + delta) * fs
                let phases = Int(periodSamples.rounded(.up))
                for phase in 0..<phases {
                    var sum: Float = 0
                    var count = 0
                    var pos = Double(phase) + 0.5
                    while pos < Double(n) {
                        sum += o[Int(pos)]
                        count += 1
                        pos += periodSamples
                    }
                    guard count > 0 else { continue }
                    let score = sum / Float(count)
                    if score > bestScore {
                        bestScore = score
                        bestPeriod = periodSamples
                        bestPhase = phase
                    }
                }
                delta += 0.01
            }
        }
        guard bestScore > 0 else { return nil }

        let period = bestPeriod / fs
        let phaseTime = Double(bestPhase) / fs

        // 3. Welcher der 16 Schläge ist der Phrasenanfang?
        //    Rund um jeden Abschnitt den Schlag suchen, an dem der Bass wirklich einsetzt
        //    bzw. wegfällt (die Abschnittserkennung ist nur auf etwa ±2 s genau).
        func strength(_ k: Int) -> Float {
            let i = Int(((phaseTime + Double(k) * period) * fs).rounded())
            guard i >= 0, i < n else { return 0 }
            return onset[max(0, i - 2)..<min(n, i + 3)].max() ?? 0
        }
        var votes = [Int](repeating: 0, count: 16)
        for anchor in anchors {
            let k0 = Int(((anchor.time - phaseTime) / period).rounded())
            var bestK = k0
            var bestValue = -Float.infinity
            for k in (k0 - 4)...(k0 + 4) {
                let value = anchor.isStart ? strength(k) - strength(k - 1) : strength(k - 1) - strength(k)
                if value > bestValue { bestValue = value; bestK = k }
            }
            for j in 0..<16 {
                let d = ((bestK - j) % 16 + 16) % 16
                if d == 0 { votes[j] += 3 } else if d % 4 == 0 { votes[j] += 1 }
            }
        }
        var offset: Int
        if let best = votes.max(), best > 0 {
            offset = votes.firstIndex(of: best) ?? 0
        } else {
            // Keine Abschnitte: erster deutlicher Kick-Einsatz gilt als Phrasenanfang
            offset = firstStrongBeat(onset: onset, phase: phaseTime, period: period, fs: fs) % 16
        }

        let phrase = 16 * period
        var origin = phaseTime + Double(offset) * period
        origin = origin.truncatingRemainder(dividingBy: phrase)
        if origin < 0 { origin += phrase }
        return BeatGrid(period: period, origin: origin)
    }

    private static func firstStrongBeat(onset: [Float], phase: Double, period: Double, fs: Double) -> Int {
        var values: [Float] = []
        var t = phase
        while Int(t * fs) < onset.count {
            values.append(onset[Int(t * fs)])
            t += period
        }
        guard !values.isEmpty else { return 0 }
        let reference = values.sorted()[Int(Double(values.count - 1) * 0.9)]
        return values.firstIndex { $0 >= reference * 0.3 && $0 > 0 } ?? 0
    }
}
