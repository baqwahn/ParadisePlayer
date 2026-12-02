import Foundation
import AVFoundation
import Accelerate

/// Ergebnis der Höhen-Prüfung: Bis zu welcher Frequenz reicht der Klang, und endet er dort abrupt?
///
/// MP3- und AAC-Encoder schneiden die Höhen je nach Bitrate hart ab (128 kbps etwa bei 16 kHz,
/// 192 kbps etwa bei 19 kHz, 320 kbps erst ab etwa 20 kHz). Eine „320er“, die bei 16 kHz
/// abbricht, wurde aus einer schlechteren Datei hochgerechnet. Musik mit natürlich wenig Höhen
/// fällt dagegen sanft ab und wird nicht markiert.
nonisolated struct SpectrumCheck: Codable, Sendable, Equatable {
    /// Obere Grenze der Höhen in Hz.
    var cutoffHz: Int
    /// Abfall an der Grenze in dB (nil = Klang reicht bis zur Nyquist-Frequenz).
    var edgeDB: Double?

    /// Harte Kante unterhalb von etwa 20 kHz: typisch für verlustbehaftete Codierung.
    var hasHardCutoff: Bool { (edgeDB ?? 0) >= 25 && cutoffHz < 19_900 }

    /// Bitrate, zu der diese Grenze typischerweise gehört.
    var likelyBitrate: Int? {
        guard hasHardCutoff else { return nil }
        switch cutoffHz {
        case ..<16_700: return 128
        case ..<17_700: return 160
        case ..<19_300: return 192
        default: return 256
        }
    }

    /// z. B. "16,2 kHz"
    var cutoffLabel: String {
        String(format: "%.1f kHz", Double(cutoffHz) / 1000).localizedDecimal
    }
}

nonisolated enum SpectrumAnalyzer {
    /// Bei Änderungen an der Messung erhöhen, dann wird neu gemessen.
    static let version = 1

    /// Misst 16 kurze Stellen (je ca. 0,2 s) zwischen 10 % und 90 % der Laufzeit.
    static func analyze(url: URL) throws -> SpectrumCheck? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let total = file.length
        let n = 8192
        let log2n = vDSP_Length(13)
        let half = n / 2
        guard total > AVAudioFramePosition(n * 8), sampleRate > 30_000,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
              let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }

        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var power = [Float](repeating: 0, count: half)
        var mono = [Float](repeating: 0, count: n)
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        let channels = Int(format.channelCount)

        let segments = 16
        var used = 0
        for i in 0..<segments {
            let fraction = 0.1 + 0.8 * Double(i) / Double(segments - 1)
            let position = AVAudioFramePosition(Double(total) * fraction)
            guard position + AVAudioFramePosition(n) < total else { continue }
            file.framePosition = position
            buffer.frameLength = 0
            try file.read(into: buffer, frameCount: AVAudioFrameCount(n))
            guard Int(buffer.frameLength) == n, let data = buffer.floatChannelData else { continue }

            // Mono-Summe mit Fenster
            mono.withUnsafeMutableBufferPointer { m in
                guard let out = m.baseAddress else { return }
                out.update(from: data[0], count: n)
                for c in 1..<max(1, channels) {
                    vDSP_vadd(out, 1, data[c], 1, out, 1, vDSP_Length(n))
                }
                window.withUnsafeBufferPointer { w in
                    vDSP_vmul(out, 1, w.baseAddress!, 1, out, 1, vDSP_Length(n))
                }
            }

            // FFT und Leistungsspektrum
            real.withUnsafeMutableBufferPointer { rp in
                imag.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    mono.withUnsafeBytes { raw in
                        vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    mags.withUnsafeMutableBufferPointer { mp in
                        vDSP_zvmags(&split, 1, mp.baseAddress!, 1, vDSP_Length(half))
                    }
                }
            }
            power.withUnsafeMutableBufferPointer { p in
                mags.withUnsafeBufferPointer { m in
                    vDSP_vadd(p.baseAddress!, 1, m.baseAddress!, 1, p.baseAddress!, 1, vDSP_Length(half))
                }
            }
            used += 1
        }
        guard used >= 6 else { return nil }

        // In 100-Hz-Bänder zusammenfassen (Mittel in dB)
        let binHz = sampleRate / Double(n)
        let db = power.map { 10 * log10(Double($0) / Double(used) + 1e-20) }
        var bands: [(hz: Double, level: Double)] = []
        var f = 1000.0
        while f + 100 < sampleRate / 2 {
            let a = Int(f / binHz), b = max(a + 1, Int((f + 100) / binHz))
            let slice = db[a..<min(b, half)]
            bands.append((f, slice.reduce(0, +) / Double(slice.count)))
            f += 100
        }
        func mean(_ lo: Double, _ hi: Double) -> Double? {
            let values = bands.filter { $0.hz >= lo && $0.hz < hi }.map(\.level)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        guard let reference = mean(1000, 4000) else { return nil }

        // Höchstes Band, das noch nennenswert Energie hat (bis 60 dB unter den Mitten)
        guard let top = bands.last(where: { $0.level > reference - 60 }) else { return nil }
        let cutoff = top.hz + 100
        var edge: Double?
        if let below = mean(cutoff - 700, cutoff - 200), let above = mean(cutoff + 200, cutoff + 700) {
            edge = below - above
        }
        return SpectrumCheck(cutoffHz: Int(cutoff), edgeDB: edge)
    }
}
