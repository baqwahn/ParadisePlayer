import Foundation

/// Eine Audiodatei im gewählten Ordner.
nonisolated struct Track: Identifiable, Hashable, Sendable {
    /// Relativer Pfad innerhalb des gewählten Ordners, dient als stabile ID.
    let id: String
    let url: URL
    let fileName: String
    var isDownloaded: Bool
    let fileSize: Int64?

    /// Fallback, solange keine Tags gelesen wurden: "Artist - Title" aus dem Dateinamen.
    var parsedArtist: String? {
        let parts = fileName.components(separatedBy: " - ")
        return parts.count >= 2 ? parts[0].trimmingCharacters(in: .whitespaces) : nil
    }

    var parsedTitle: String {
        let parts = fileName.components(separatedBy: " - ")
        guard parts.count >= 2 else { return fileName }
        return parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
    }
}

/// Gespeicherte Informationen pro Track (Bewertung, BPM, Tonart, Tags).
nonisolated struct TrackInfo: Codable, Sendable, Equatable {
    var title: String?
    var artist: String?
    var bpm: Double?
    var bpmFromTag = false
    var camelot: String?
    var rating = 0
    var tagsVersion = 0
    /// Integrierte Lautheit (LUFS) und True Peak (dBTP), nil = noch nicht gemessen.
    var lufs: Double?
    var truePeak: Double?
    /// Zugeordnete Kategorien (IDs aus den Einstellungen), ein Track kann in mehreren sein.
    var categories: [UUID] = []
    /// Von Hand korrigierte Felder: werden beim erneuten Tag-Lesen und von der Analyse nicht überschrieben.
    var titleEdited = false
    var artistEdited = false
    var bpmEdited = false
    var keyEdited = false

    var hasEdits: Bool { titleEdited || artistEdited || bpmEdited || keyEdited }

    init() {}

    enum CodingKeys: String, CodingKey {
        case title, artist, bpm, bpmFromTag, camelot, rating, tagsVersion, lufs, truePeak, categories
        case titleEdited, artistEdited, bpmEdited, keyEdited
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        bpm = try c.decodeIfPresent(Double.self, forKey: .bpm)
        bpmFromTag = try c.decodeIfPresent(Bool.self, forKey: .bpmFromTag) ?? false
        camelot = try c.decodeIfPresent(String.self, forKey: .camelot)
        rating = try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0
        tagsVersion = try c.decodeIfPresent(Int.self, forKey: .tagsVersion) ?? 0
        lufs = try c.decodeIfPresent(Double.self, forKey: .lufs)
        truePeak = try c.decodeIfPresent(Double.self, forKey: .truePeak)
        categories = try c.decodeIfPresent([UUID].self, forKey: .categories) ?? []
        titleEdited = try c.decodeIfPresent(Bool.self, forKey: .titleEdited) ?? false
        artistEdited = try c.decodeIfPresent(Bool.self, forKey: .artistEdited) ?? false
        bpmEdited = try c.decodeIfPresent(Bool.self, forKey: .bpmEdited) ?? false
        keyEdited = try c.decodeIfPresent(Bool.self, forKey: .keyEdited) ?? false
    }

    /// True Peak über -1 dBTP gilt als kritisch (Gefahr von Übersteuerung nach Codierung).
    var isPeakCritical: Bool { (truePeak ?? -100) > -1 }

    /// Herz-Modus: ab 4 Sternen gilt ein Track als "mit Herz".
    var isHearted: Bool { rating >= 4 }
}

/// Farbschema der Wellenform: Bass, Mitten, Höhen und LUFS-Linie (als Hex-Werte).
nonisolated enum WaveformPalette: String, Codable, CaseIterable, Identifiable, Sendable {
    case sunset, classic, neonNight, ocean, mono, aurora, deepSea, triad, zest, noir
    var id: String { rawValue }

    var label: String {
        switch self {
        case .sunset: "Sunset"
        case .classic: "Classic"
        case .neonNight: "Neon Night"
        case .ocean: "Ocean"
        case .mono: "Mono"
        case .aurora: "Aurora"
        case .deepSea: "Deep Sea"
        case .triad: "Triad"
        case .zest: "Zest"
        case .noir: "Noir"
        }
    }

    var subtitle: String {
        switch self {
        case .sunset: "Magenta, Orange, Gelb"
        case .classic: "Blau, Orange, Weiß (Rekordbox-Stil)"
        case .neonNight: "Violett, Pink, Orange"
        case .ocean: "Petrol, Pink, Weiß"
        case .mono: "Grau- und Cremetöne"
        case .aurora: "Petrol, Türkis, Mint"
        case .deepSea: "Tiefblau, Blaugrün, Aqua"
        case .triad: "Magenta, Himmelblau, Limette"
        case .zest: "Grün, Bernstein, Limette"
        case .noir: "Weiß, Grau, Schwarz"
        }
    }

    /// (Bass, Mitten, Höhen, LUFS-Linie)
    var hex: (bass: UInt32, mid: UInt32, high: UInt32, curve: UInt32) {
        switch self {
        case .sunset: (bass: 0xC2185B, mid: 0xFF7A1A, high: 0xFFD23F, curve: 0x4FD1F5)
        case .classic: (bass: 0x2457FF, mid: 0xFF9A1F, high: 0xF2EFE4, curve: 0xFFE14D)
        case .neonNight: (bass: 0x7646DD, mid: 0xF0287A, high: 0xFF7A1A, curve: 0x4FD1F5)
        case .ocean: (bass: 0x00897B, mid: 0xF0287A, high: 0xF2EFE4, curve: 0xFFD23F)
        case .mono: (bass: 0x5E5A52, mid: 0xA9A396, high: 0xF2EFE4, curve: 0xF0287A)
        case .aurora: (bass: 0x0F9D8A, mid: 0x2EC4D6, high: 0xA8F0C6, curve: 0xF0287A)
        case .deepSea: (bass: 0x1E40AF, mid: 0x14B8A6, high: 0xB8F3FF, curve: 0xFFD23F)
        case .triad: (bass: 0xF54AD7, mid: 0x4AD7F5, high: 0xD7F54A, curve: 0xF2EFE4)
        case .zest: (bass: 0x82F54A, mid: 0xF5BE4A, high: 0xD7F54A, curve: 0x4FD1F5)
        case .noir: (bass: 0xFFFFFF, mid: 0x8E8E93, high: 0x1C1C1F, curve: 0xF0287A)
        }
    }
}

/// Eigene Kategorie zum Einsortieren von Tracks (z. B. Radio-Channels oder DJ-Crates).
nonisolated struct TrackCategory: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    /// Index in die Kategorie-Farbpalette (siehe Theme)
    var colorIndex: Int

    static let colorCount = 8
}

/// Filter der Trackliste nach Kategorie (wird nicht gespeichert).
nonisolated enum CategoryFilter: Hashable, Sendable {
    case any
    case none
    case category(UUID)
}

/// Etappen beim automatischen Vorhören.
nonisolated enum PreviewStage: String, CaseIterable, Identifiable, Sendable {
    case intro, breakdown, drop
    var id: String { rawValue }
    var label: String {
        switch self {
        case .intro: "INTRO"
        case .breakdown: "BREAK"
        case .drop: "DROP"
        }
    }
}

/// Bewertungsart: fünf Sterne oder ein Herz (an/aus).
/// Intern wird immer `rating` 0–5 gespeichert, Herz an = 5, Herz aus = 0.
nonisolated enum RatingStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case stars, heart
    var id: String { rawValue }
    var label: String {
        switch self {
        case .stars: "Sterne (1–5)"
        case .heart: "Herz"
        }
    }
}

nonisolated enum StartMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case beginning, seconds30, quarter
    var id: String { rawValue }
    var label: String {
        switch self {
        case .beginning: "Anfang"
        case .seconds30: "Nach 30 Sekunden"
        case .quarter: "Bei 25 % der Laufzeit"
        }
    }
}

nonisolated struct AppSettings: Codable, Sendable {
    var minBPM: Double = 80
    var jumpBeats = 16
    var pitchRange: Double = 8
    var startMode: StartMode = .beginning
    var autoPlayNext = true
    var ratingStyle: RatingStyle = .stars
    /// Ziel-Lautheit in LUFS, daraus wird die nötige Korrektur berechnet.
    var loudnessTarget: Double = -14
    /// LUFS-Verlauf und Peak-Markierungen in der Wellenform anzeigen.
    var showLoudnessCurve = true
    var waveformPalette: WaveformPalette = .sunset
    var categories: [TrackCategory] = []
    /// Abschnitts-Marker (BEAT, BREAK, DROP, OUTRO) in der Wellenform anzeigen.
    var showCuePoints = true
    /// Vorhören: Dauer je Etappe in Sekunden, 0 = Etappe aus
    var previewIntro = 15
    var previewBreak = 15
    var previewDrop = 20

    init() {}

    enum CodingKeys: String, CodingKey {
        case minBPM, jumpBeats, pitchRange, startMode, autoPlayNext, ratingStyle, loudnessTarget, showLoudnessCurve, waveformPalette, categories, showCuePoints, previewIntro, previewBreak, previewDrop
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        minBPM = try c.decodeIfPresent(Double.self, forKey: .minBPM) ?? d.minBPM
        jumpBeats = try c.decodeIfPresent(Int.self, forKey: .jumpBeats) ?? d.jumpBeats
        pitchRange = try c.decodeIfPresent(Double.self, forKey: .pitchRange) ?? d.pitchRange
        startMode = try c.decodeIfPresent(StartMode.self, forKey: .startMode) ?? d.startMode
        autoPlayNext = try c.decodeIfPresent(Bool.self, forKey: .autoPlayNext) ?? d.autoPlayNext
        ratingStyle = try c.decodeIfPresent(RatingStyle.self, forKey: .ratingStyle) ?? d.ratingStyle
        loudnessTarget = try c.decodeIfPresent(Double.self, forKey: .loudnessTarget) ?? d.loudnessTarget
        showLoudnessCurve = try c.decodeIfPresent(Bool.self, forKey: .showLoudnessCurve) ?? d.showLoudnessCurve
        waveformPalette = try c.decodeIfPresent(WaveformPalette.self, forKey: .waveformPalette) ?? d.waveformPalette
        categories = try c.decodeIfPresent([TrackCategory].self, forKey: .categories) ?? d.categories
        showCuePoints = try c.decodeIfPresent(Bool.self, forKey: .showCuePoints) ?? d.showCuePoints
        previewIntro = try c.decodeIfPresent(Int.self, forKey: .previewIntro) ?? d.previewIntro
        previewBreak = try c.decodeIfPresent(Int.self, forKey: .previewBreak) ?? d.previewBreak
        previewDrop = try c.decodeIfPresent(Int.self, forKey: .previewDrop) ?? d.previewDrop
    }

    static let defaultsKey = "appSettings"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

nonisolated enum TrackFilter: String, CaseIterable, Identifiable, Sendable {
    case all, unrated, rated, top
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "Alle"
        case .unrated: "Neu"
        case .rated: "Bewertet"
        case .top: "4+"
        }
    }

    /// Im Herz-Modus gibt es nur Alle, Neu (ohne Herz) und Herz.
    static func cases(for style: RatingStyle) -> [TrackFilter] {
        style == .heart ? [.all, .unrated, .top] : allCases
    }

    func label(for style: RatingStyle) -> String {
        guard style == .heart else { return label }
        switch self {
        case .all: return "Alle"
        case .unrated: return "Neu"
        case .rated, .top: return "Herz"
        }
    }
}

nonisolated enum TrackSort: String, CaseIterable, Identifiable, Sendable {
    case name, bpm, camelot, rating
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: "Name"
        case .bpm: "BPM"
        case .camelot: "Tonart"
        case .rating: "Bewertung"
        }
    }
}

nonisolated enum LoadState: Equatable, Sendable {
    case idle, downloading, loading, ready, failed
}
