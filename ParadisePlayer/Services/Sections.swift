import Foundation

/// Automatisch erkannte Stelle im Track.
nonisolated struct CuePoint: Hashable, Sendable {
    enum Kind: String, Sendable {
        case beatIn, breakdown, drop, outro

        var label: String {
            switch self {
            case .beatIn: "BEAT"
            case .breakdown: "BREAK"
            case .drop: "DROP"
            case .outro: "OUTRO"
            }
        }
    }

    var time: Double
    var kind: Kind
}

/// Erkennt Abschnitte elektronischer Tracks anhand des Bassbands der Wellenform:
/// Bass setzt ein (BEAT), fällt weg (BREAK), kommt zurück (DROP), endet (OUTRO).
/// Braucht keinen eigenen Durchlauf durch die Audiodatei, nur die vorhandenen Wellenform-Daten.
nonisolated enum SectionDetector {

    static func detect(waveform: Waveform, duration: Double, bpm: Double?) -> [CuePoint] {
        guard let low = waveform.low, low.count > 50, duration > 30 else { return [] }
        let n = low.count
        let bucket = duration / Double(n)

        // 1. Bassverlauf über ca. 2 Sekunden glätten (zentriertes Fenster)
        let half = max(1, Int((1.0 / bucket).rounded()))
        var prefix = [Float](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + low[i] }
        let smooth: [Float] = (0..<n).map { i in
            let a = max(0, i - half), b = min(n, i + half + 1)
            return (prefix[b] - prefix[a]) / Float(b - a)
        }

        // 2. Schwelle relativ zum "typischen" Basspegel des Tracks
        let reference = smooth.sorted()[Int(Double(n) * 0.75)]
        guard reference > 0.01 else { return [] }   // kaum Bass, z. B. Ambient
        let threshold = reference * 0.45
        var on = smooth.map { $0 > threshold }

        // 3. Kurze Abschnitte (unter ca. 8 Sekunden bzw. 4 Takten) zusammenführen
        var minSeconds = 8.0
        if let bpm, bpm > 0 { minSeconds = max(minSeconds, 4 * 4 * 60 / bpm) }
        mergeShortRuns(&on, minLength: max(2, Int((minSeconds / bucket).rounded())))

        // 4. Übergänge in Marker übersetzen
        let runs = makeRuns(on)
        guard runs.count > 1 else { return [] }
        var cues: [CuePoint] = []
        var hadBass = runs[0].value
        for r in 1..<runs.count {
            let run = runs[r]
            let time = Double(run.start) * bucket
            if run.value {
                cues.append(CuePoint(time: time, kind: hadBass ? .drop : .beatIn))
                hadBass = true
            } else {
                let isLast = r == runs.count - 1
                cues.append(CuePoint(time: time, kind: isLast ? .outro : .breakdown))
            }
        }

        // 5. Auf den nächsten Takt einrasten, wenn BPM bekannt sind
        if let bpm, bpm > 0 {
            let bar = 4 * 60 / bpm
            let anchor = Double(on.firstIndex(of: true) ?? 0) * bucket
            cues = cues.map { cue in
                let snapped = anchor + ((cue.time - anchor) / bar).rounded() * bar
                return CuePoint(time: min(max(0, snapped), duration), kind: cue.kind)
            }
        }
        return cues
    }

    private struct Run { var start: Int; var length: Int; var value: Bool }

    private static func makeRuns(_ values: [Bool]) -> [Run] {
        var runs: [Run] = []
        for (i, v) in values.enumerated() {
            if let last = runs.last, last.value == v {
                runs[runs.count - 1].length += 1
            } else {
                runs.append(Run(start: i, length: 1, value: v))
            }
        }
        return runs
    }

    /// Kippt wiederholt den kürzesten inneren Abschnitt, bis alle lang genug sind.
    private static func mergeShortRuns(_ values: inout [Bool], minLength: Int) {
        while true {
            let runs = makeRuns(values)
            guard runs.count > 2 else { return }
            let inner = runs.indices.dropFirst().dropLast()
            guard let shortest = inner.min(by: { runs[$0].length < runs[$1].length }),
                  runs[shortest].length < minLength else { return }
            let run = runs[shortest]
            for i in run.start..<(run.start + run.length) { values[i].toggle() }
        }
    }
}
