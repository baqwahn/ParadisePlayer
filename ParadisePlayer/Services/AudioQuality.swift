import Foundation
import AudioToolbox

/// Technische Angaben einer Audiodatei: Format, Bitrate, Samplerate, Bittiefe.
nonisolated struct AudioQuality: Codable, Sendable, Equatable {
    /// "MP3", "AAC", "ALAC", "FLAC", "WAV", "AIFF" …
    var format: String
    /// Durchschnittliche Bitrate in kbps (bei verlustfreien Formaten informativ).
    var bitrate: Int?
    var sampleRate: Int
    /// Nur bei verlustfreien Formaten (16, 24 …).
    var bitDepth: Int?
    var isLossy: Bool

    /// Unter 320 kbps (mit kleiner Toleranz für Schwankungen bei VBR und Rundung).
    var isLowBitrate: Bool {
        guard isLossy, let bitrate, bitrate > 0 else { return false }
        return bitrate < 315
    }

    /// z. B. "MP3 320 · 44,1 kHz" oder "FLAC 24 Bit · 48 kHz"
    var label: String {
        let rate = sampleRate % 1000 == 0
            ? "\(sampleRate / 1000)"
            : String(format: "%.1f", Double(sampleRate) / 1000).localizedDecimal
        var first = format
        if isLossy, let bitrate { first += " \(bitrate)" }
        else if let bitDepth { first += " \(bitDepth) Bit" }
        return "\(first) · \(rate) kHz"
    }
}

/// Liest die Angaben aus dem Dateikopf (schnell, ohne zu dekodieren).
nonisolated enum AudioQualityReader {
    /// Bei Änderungen an der Erkennung erhöhen, dann wird neu gelesen.
    static let version = 1

    static func read(url: URL) -> AudioQuality? {
        var fileID: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &fileID) == noErr, let file = fileID else { return nil }
        defer { AudioFileClose(file) }

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &asbd) == noErr else { return nil }

        let ext = url.pathExtension.lowercased()
        let format: String
        let lossy: Bool
        switch asbd.mFormatID {
        case kAudioFormatMPEGLayer3: format = "MP3"; lossy = true
        case kAudioFormatMPEGLayer2: format = "MP2"; lossy = true
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD:
            format = "AAC"; lossy = true
        case kAudioFormatAppleLossless: format = "ALAC"; lossy = false
        case kAudioFormatFLAC: format = "FLAC"; lossy = false
        case kAudioFormatLinearPCM:
            format = ["aif", "aiff", "aifc"].contains(ext) ? "AIFF" : "WAV"
            lossy = false
        default:
            format = ext.uppercased()
            lossy = !["wav", "aif", "aiff", "flac"].contains(ext)
        }

        // Bitrate: Audiodaten (ohne Tags und Cover) geteilt durch die Dauer, sonst Angabe der Datei
        var bitrate: Int?
        var bytes: UInt64 = 0
        var bytesSize = UInt32(MemoryLayout<UInt64>.size)
        var duration: Float64 = 0
        var durationSize = UInt32(MemoryLayout<Float64>.size)
        if AudioFileGetProperty(file, kAudioFilePropertyAudioDataByteCount, &bytesSize, &bytes) == noErr,
           AudioFileGetProperty(file, kAudioFilePropertyEstimatedDuration, &durationSize, &duration) == noErr,
           duration > 1, bytes > 0 {
            bitrate = Int((Double(bytes) * 8 / duration / 1000).rounded())
        }
        if bitrate == nil {
            var rate: UInt32 = 0
            var rateSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioFileGetProperty(file, kAudioFilePropertyBitRate, &rateSize, &rate) == noErr, rate > 0 {
                bitrate = Int((Double(rate) / 1000).rounded())
            }
        }
        // Gängige CBR-Werte nicht als 319 oder 321 anzeigen
        if lossy, let b = bitrate {
            let standard = [96, 112, 128, 160, 192, 224, 256, 320]
            if let near = standard.first(where: { abs($0 - b) <= 2 }) { bitrate = near }
        }

        var depth: Int?
        if !lossy {
            if asbd.mBitsPerChannel > 0 {
                depth = Int(asbd.mBitsPerChannel)
            } else {
                // ALAC und FLAC: Bittiefe steckt in den Format-Flags
                switch asbd.mFormatFlags {
                case 1: depth = 16
                case 2: depth = 20
                case 3: depth = 24
                case 4: depth = 32
                default: depth = nil
                }
            }
        }

        return AudioQuality(
            format: format,
            bitrate: bitrate,
            sampleRate: Int(asbd.mSampleRate.rounded()),
            bitDepth: depth,
            isLossy: lossy
        )
    }
}
