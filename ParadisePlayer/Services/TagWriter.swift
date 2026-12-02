import Foundation
import AVFoundation

/// Von Hand korrigierte Werte, die beim Export in die Datei geschrieben werden.
/// nil = Feld nicht angefasst, die Datei behält ihren Wert.
nonisolated struct TagEdits: Sendable {
    var title: String?
    var artist: String?
    var bpm: Double?
    var camelot: String?
    /// Tonart wurde in der App entfernt: TKEY aus der Datei löschen.
    var removeKey = false
    /// Bewertung 1–5 (Herz = 5). nil = unbewertet, vorhandene Bewertungen in der Datei bleiben.
    var rating: Int?

    var isEmpty: Bool { title == nil && artist == nil && bpm == nil && camelot == nil && !removeKey && rating == nil }

    init(info: TrackInfo) {
        if info.titleEdited { title = info.title }
        if info.artistEdited { artist = info.artist }
        if info.bpmEdited { bpm = info.bpm }
        if info.keyEdited {
            camelot = info.camelot
            removeKey = info.camelot == nil
        }
        if (1...5).contains(info.rating) { rating = info.rating }
    }
}

/// Schreibt Titel, Interpret, BPM und Tonart in MP3 (ID3v2) und M4A (iTunes-Tags).
/// Alle anderen Tags (Cover, Kommentare, Mixed-In-Key-Felder, Genre …) bleiben erhalten.
nonisolated enum TagWriter {

    enum Outcome: Sendable {
        case written
        /// Nichts korrigiert, Datei unverändert.
        case unchanged
        /// Format kann (noch) nicht beschrieben werden, z. B. AIFF, WAV, FLAC.
        case unsupported
        case failed
    }

    enum WriteError: Error { case unsupportedTag, exportFailed }

    static func canWrite(_ url: URL) -> Bool {
        ["mp3", "m4a", "aac", "mp4"].contains(url.pathExtension.lowercased())
    }

    static func apply(_ edits: TagEdits, to url: URL) async -> Outcome {
        guard !edits.isEmpty else { return .unchanged }
        do {
            switch url.pathExtension.lowercased() {
            case "mp3":
                try coordinatedWrite(url) { try writeID3(edits, to: $0) }
                return .written
            case "m4a", "aac", "mp4":
                // Bewertungen haben in M4A kein verbreitetes Feld
                return try await writeMP4(edits, to: url) ? .written : .unchanged
            default:
                return .unsupported
            }
        } catch {
            print("TagWriter: \(url.lastPathComponent): \(error)")
            return .failed
        }
    }

    private static func coordinatedWrite(_ url: URL, _ work: (URL) throws -> Void) throws {
        var coordError: NSError?
        var workError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
            do { try work(u) } catch { workError = error }
        }
        if let coordError { throw coordError }
        if let workError { throw workError }
    }

    // MARK: MP3 / ID3v2

    private struct Frame {
        let id: String
        let flags: [UInt8]
        let body: [UInt8]
    }

    static func writeID3(_ edits: TagEdits, to url: URL) throws {
        let data = try Data(contentsOf: url)
        let bytes = [UInt8](data)

        var version: UInt8 = 3
        var frames: [Frame] = []
        var audioStart = 0

        // Vorhandenes ID3v2-Tag einlesen
        if bytes.count >= 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 {
            let major = bytes[3]
            let flags = bytes[5]
            let size = syncsafe(bytes, 6)
            let tagEnd = 10 + size
            guard major == 3 || major == 4, flags & 0x80 == 0, tagEnd <= bytes.count else {
                throw WriteError.unsupportedTag
            }
            version = major
            audioStart = tagEnd + (major == 4 && flags & 0x10 != 0 ? 10 : 0)

            var pos = 10
            if flags & 0x40 != 0 { // erweiterter Header
                pos += major == 4 ? syncsafe(bytes, pos) : 4 + bigEndian(bytes, pos)
            }
            while pos + 10 <= tagEnd {
                if bytes[pos] == 0 { break } // Füllbytes
                guard let id = String(bytes: bytes[pos..<pos + 4], encoding: .ascii),
                      id.allSatisfy({ $0.isUppercase || $0.isNumber }) else { break }
                let frameSize = major == 4 ? syncsafe(bytes, pos + 4) : bigEndian(bytes, pos + 4)
                let bodyStart = pos + 10
                let bodyEnd = bodyStart + frameSize
                guard frameSize >= 0, bodyEnd <= tagEnd else { break }
                frames.append(Frame(id: id, flags: Array(bytes[pos + 8..<pos + 10]), body: Array(bytes[bodyStart..<bodyEnd])))
                pos = bodyEnd
            }
        }

        // Korrigierte Felder ersetzen, alles andere behalten
        var replaced = Set<String>()
        var newFrames: [Frame] = []
        if let title = edits.title {
            replaced.insert("TIT2")
            newFrames.append(Frame(id: "TIT2", flags: [0, 0], body: textBody(title, version: version)))
        }
        if let artist = edits.artist {
            replaced.insert("TPE1")
            newFrames.append(Frame(id: "TPE1", flags: [0, 0], body: textBody(artist, version: version)))
        }
        if let bpm = edits.bpm {
            replaced.insert("TBPM")
            newFrames.append(Frame(id: "TBPM", flags: [0, 0], body: textBody(String(Int(bpm.rounded())), version: version)))
        }
        if edits.camelot != nil || edits.removeKey {
            replaced.insert("TKEY")
            if let key = edits.camelot {
                newFrames.append(Frame(id: "TKEY", flags: [0, 0], body: textBody(key, version: version)))
            }
        }
        // Bewertung als POPM ("Popularimeter"), einmal im Windows-Format (gelesen von Windows,
        // MusicBee, Mp3tag, foobar2000 …) und einmal für Traktor. Andere POPM-Einträge bleiben.
        var replacedRatings = Set<String>()
        if let stars = edits.rating {
            let windows = [0, 1, 64, 128, 196, 255][stars]
            let traktor = stars * 51
            for (email, value) in [(Self.popmWindows, windows), (Self.popmTraktor, traktor)] {
                replacedRatings.insert(email)
                newFrames.append(Frame(id: "POPM", flags: [0, 0], body: Array(email.utf8) + [0, UInt8(value)]))
            }
        }
        frames = newFrames + frames.filter { frame in
            if replaced.contains(frame.id) { return false }
            if frame.id == "POPM", let email = Self.popmEmail(frame.body), replacedRatings.contains(email) { return false }
            return true
        }

        // Neues Tag zusammensetzen
        var tag: [UInt8] = []
        for frame in frames {
            tag += Array(frame.id.utf8)
            tag += version == 4 ? syncsafeBytes(frame.body.count) : bigEndianBytes(frame.body.count)
            tag += frame.flags
            tag += frame.body
        }
        tag += [UInt8](repeating: 0, count: 1024) // Platz für spätere Änderungen

        var out = Data([0x49, 0x44, 0x33, version, 0, 0] + syncsafeBytes(tag.count) + tag)
        var audio = audioStart < data.count ? Data(data[audioStart...]) : Data()

        // Altes ID3v1-Tag am Ende (128 Bytes) mitziehen
        if audio.count >= 128 {
            let v1 = audio.count - 128
            if audio[v1] == 0x54, audio[v1 + 1] == 0x41, audio[v1 + 2] == 0x47 {
                if let title = edits.title { audio.replaceSubrange(v1 + 3..<v1 + 33, with: latin1Field(title, length: 30)) }
                if let artist = edits.artist { audio.replaceSubrange(v1 + 33..<v1 + 63, with: latin1Field(artist, length: 30)) }
            }
        }
        out.append(audio)
        try out.write(to: url, options: .atomic)
    }

    static let popmWindows = "Windows Media Player 9 Series"
    static let popmTraktor = "traktor@native-instruments.de"

    private static func popmEmail(_ body: [UInt8]) -> String? {
        guard let end = body.firstIndex(of: 0) else { return nil }
        return String(bytes: body[..<end], encoding: .isoLatin1)
    }

    /// Textframe: ID3v2.4 in UTF-8, ID3v2.3 in Latin-1 oder UTF-16 mit BOM.
    private static func textBody(_ text: String, version: UInt8) -> [UInt8] {
        if version == 4 { return [3] + Array(text.utf8) }
        if let latin = text.data(using: .isoLatin1) { return [0] + [UInt8](latin) }
        var body: [UInt8] = [1, 0xFF, 0xFE]
        for unit in text.utf16 { body += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
        return body
    }

    private static func latin1Field(_ text: String, length: Int) -> Data {
        var d = text.data(using: .isoLatin1, allowLossyConversion: true) ?? Data()
        if d.count > length { d = d.prefix(length) }
        d.append(Data(count: length - d.count))
        return d
    }

    private static func syncsafe(_ b: [UInt8], _ i: Int) -> Int {
        Int(b[i] & 0x7F) << 21 | Int(b[i + 1] & 0x7F) << 14 | Int(b[i + 2] & 0x7F) << 7 | Int(b[i + 3] & 0x7F)
    }

    private static func bigEndian(_ b: [UInt8], _ i: Int) -> Int {
        Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
    }

    private static func syncsafeBytes(_ n: Int) -> [UInt8] {
        [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
    }

    private static func bigEndianBytes(_ n: Int) -> [UInt8] {
        [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
    }

    // MARK: M4A / iTunes-Tags

    /// Schreibt über Apples Bordmittel (ohne Neucodierung). Die Tonart hat in M4A kein
    /// Standardfeld, sie wird deshalb hier nicht geschrieben.
    @discardableResult
    static func writeMP4(_ edits: TagEdits, to url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        var items = try await asset.load(.metadata)

        var remove: [AVMetadataIdentifier] = []
        var add: [AVMetadataItem] = []
        if let title = edits.title {
            remove += [.iTunesMetadataSongName, .commonIdentifierTitle, .quickTimeMetadataTitle]
            add.append(item(.iTunesMetadataSongName, title as NSString))
        }
        if let artist = edits.artist {
            remove += [.iTunesMetadataArtist, .commonIdentifierArtist, .quickTimeMetadataArtist]
            add.append(item(.iTunesMetadataArtist, artist as NSString))
        }
        if let bpm = edits.bpm {
            remove.append(.iTunesMetadataBeatsPerMin)
            let tempo = item(.iTunesMetadataBeatsPerMin, NSNumber(value: Int16(clamping: Int(bpm.rounded()))))
            tempo.dataType = kCMMetadataBaseDataType_SInt16 as String
            add.append(tempo)
        }
        guard !add.isEmpty else { return false }
        items = items.filter { item in
            guard let id = item.identifier else { return true }
            return !remove.contains(id)
        } + add

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw WriteError.exportFailed
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(url.pathExtension)
        session.metadata = items

        if #available(iOS 18, macOS 15, *) {
            try await session.export(to: temp, as: .m4a)
        } else {
            session.outputURL = temp
            session.outputFileType = .m4a
            nonisolated(unsafe) let s = session
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                s.exportAsynchronously { cont.resume() }
            }
            guard s.status == .completed else { throw s.error ?? WriteError.exportFailed }
        }

        defer { try? FileManager.default.removeItem(at: temp) }
        try coordinatedWrite(url) { target in
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temp)
        }
        return true
    }

    private static func item(_ id: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol) -> AVMutableMetadataItem {
        let m = AVMutableMetadataItem()
        m.identifier = id
        m.value = value
        return m
    }
}
