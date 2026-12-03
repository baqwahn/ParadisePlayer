import AVFoundation

/// Vorab-Analyse beim Einlesen des Ordners: Wellenform und Lautheit in **einem** Lesedurchgang.
/// Was schon im Zwischenspeicher liegt, wird übersprungen.
nonisolated enum TrackAnalyzer {

    /// Berechnet fehlende Wellenform und/oder Lautheit und legt beides im Zwischenspeicher ab.
    /// Gibt die Lautheit zurück (neu gemessen oder aus dem Zwischenspeicher).
    static func preanalyze(url: URL, cacheKey: String) throws -> LoudnessResult? {
        let needWaveform = !WaveformGenerator.isCached(key: cacheKey)
        let existing = LoudnessAnalyzer.cached(key: cacheKey)
        if !needWaveform, let existing { return existing }

        let file = try AVAudioFile(forReading: url)
        let chunk: AVAudioFrameCount = 65_536
        let format = file.processingFormat
        guard file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return existing }

        let waveform = needWaveform ? WaveformBuilder(format: format, totalFrames: file.length, chunk: Int(chunk)) : nil
        let loudness = existing == nil ? LoudnessBuilder(format: format, chunk: Int(chunk)) : nil

        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0 else { break }
            waveform?.process(buffer)
            loudness?.process(buffer)
        }

        if let waveform {
            let (overview, detail) = waveform.finish()
            WaveformGenerator.save(overview, detail, key: cacheKey)
        }
        var result = existing
        if let loudness, let measured = loudness.finish() {
            LoudnessAnalyzer.save(measured, key: cacheKey)
            result = measured
        }
        return result
    }
}
