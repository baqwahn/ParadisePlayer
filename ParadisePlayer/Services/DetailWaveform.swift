import Foundation

/// Hochaufgelöste Wellenform für die Zoom-Ansicht: 150 Punkte pro Sekunde,
/// Spitzenpegel und drei Frequenzbänder, kompakt als 8-Bit-Werte gespeichert
/// (ca. 300 KB für einen 7-Minuten-Track).
nonisolated struct DetailWaveform: Sendable {
    static let pointsPerSecond = 150.0
    /// So viele Tracks bleiben im Zwischenspeicher, ältere werden gelöscht.
    /// Großzügig, damit beim Vorab-Analysieren ganzer Ordner nichts gleich wieder gelöscht wird (ca. 200 KB je Track).
    static let cacheLimit = 2000

    var peaks: [UInt8]
    var low: [UInt8]
    var mid: [UInt8]
    var high: [UInt8]

    var count: Int { peaks.count }

    static let empty = DetailWaveform(peaks: [], low: [], mid: [], high: [])

    /// Wandelt Werte 0...1 in 8 Bit um.
    static func quantize(_ values: [Float]) -> [UInt8] {
        values.map { UInt8(min(255, max(0, ($0 * 255).rounded()))) }
    }

    // MARK: Speichern und Laden

    private static let magic: [UInt8] = Array("PPDW".utf8)

    static var cacheDirectory: URL {
        let dir = URL.cachesDirectory.appending(path: "WaveformDetail", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cacheURL(for key: String) -> URL {
        cacheDirectory.appending(path: key + ".bin")
    }

    func data() -> Data {
        var d = Data(Self.magic)
        var n = UInt32(count).littleEndian
        withUnsafeBytes(of: &n) { d.append(contentsOf: $0) }
        d.append(contentsOf: peaks)
        d.append(contentsOf: low)
        d.append(contentsOf: mid)
        d.append(contentsOf: high)
        return d
    }

    init(peaks: [UInt8], low: [UInt8], mid: [UInt8], high: [UInt8]) {
        self.peaks = peaks
        self.low = low
        self.mid = mid
        self.high = high
    }

    init?(data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[0..<4]) == Self.magic else { return nil }
        let n = Int(UInt32(bytes[4]) | UInt32(bytes[5]) << 8 | UInt32(bytes[6]) << 16 | UInt32(bytes[7]) << 24)
        guard bytes.count == 8 + 4 * n else { return nil }
        var offset = 8
        func take() -> [UInt8] {
            defer { offset += n }
            return Array(bytes[offset..<(offset + n)])
        }
        peaks = take()
        low = take()
        mid = take()
        high = take()
    }

    static func load(key: String) -> DetailWaveform? {
        let url = cacheURL(for: key)
        guard let data = try? Data(contentsOf: url), let detail = DetailWaveform(data: data) else { return nil }
        // Zuletzt benutzt: Datum aktualisieren, damit die Datei beim Aufräumen bleibt
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path(percentEncoded: false))
        return detail
    }

    func save(key: String) {
        try? data().write(to: Self.cacheURL(for: key), options: .atomic)
        Self.pruneCache()
    }

    /// Behält nur die zuletzt benutzten Dateien.
    static func pruneCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey]
        ), files.count > cacheLimit else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for file in sorted.dropFirst(cacheLimit) {
            try? fm.removeItem(at: file)
        }
    }
}
