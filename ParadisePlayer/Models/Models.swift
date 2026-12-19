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
    /// Format, Bitrate, Samplerate (nil = noch nicht gelesen).
    var quality: AudioQuality?
    var qualityVersion = 0
    /// Eigene Notiz, z. B. „gut als Opener“.
    var note: String?
    /// Höhen-Prüfung (Fake-320-Erkennung).
    var spectrum: SpectrumCheck?
    var spectrumVersion = 0
    /// Zeitpunkt der letzten Änderung durch den Nutzer (Bewertung, Notiz, Kategorien, Korrekturen),
    /// entscheidet beim Abgleich zwischen Geräten.
    var userModified: Date?
    /// Eigene Cue-Punkte (Pads A–H) und ausgeblendete automatische Vorschläge.
    var hotCues: [HotCue] = []
    var hiddenAutoCues: [Int] = []

    var hasEdits: Bool { titleEdited || artistEdited || bpmEdited || keyEdited }

    init() {}

    enum CodingKeys: String, CodingKey {
        case title, artist, bpm, bpmFromTag, camelot, rating, tagsVersion, lufs, truePeak, categories
        case titleEdited, artistEdited, bpmEdited, keyEdited, quality, qualityVersion, note, spectrum, spectrumVersion, userModified, hotCues, hiddenAutoCues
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
        quality = try c.decodeIfPresent(AudioQuality.self, forKey: .quality)
        qualityVersion = try c.decodeIfPresent(Int.self, forKey: .qualityVersion) ?? 0
        note = try c.decodeIfPresent(String.self, forKey: .note)
        spectrum = try c.decodeIfPresent(SpectrumCheck.self, forKey: .spectrum)
        spectrumVersion = try c.decodeIfPresent(Int.self, forKey: .spectrumVersion) ?? 0
        userModified = try c.decodeIfPresent(Date.self, forKey: .userModified)
        hotCues = try c.decodeIfPresent([HotCue].self, forKey: .hotCues) ?? []
        hiddenAutoCues = try c.decodeIfPresent([Int].self, forKey: .hiddenAutoCues) ?? []
    }

    /// True Peak über -1 dBTP gilt als kritisch (Gefahr von Übersteuerung nach Codierung).
    var isPeakCritical: Bool { (truePeak ?? -100) > -1 }

    /// Verdacht auf hochgerechnete Datei: kurzer Hinweis, sonst nil.
    /// MP3/AAC ab 256 kbps mit Höhen-Grenze einer kleineren Bitrate, oder WAV/FLAC/AIFF mit MP3-typischer Kante.
    var fakeHint: String? {
        guard let quality, let spectrum, let likely = spectrum.likelyBitrate else { return nil }
        if quality.isLossy {
            guard let bitrate = quality.bitrate, bitrate >= 256, likely <= 192 else { return nil }
            return tr("Fake? klingt nach \(likely) kbps", "Fake? sounds like \(likely) kbps")
        }
        return tr("Aus MP3? (~\(likely) kbps)", "From MP3? (~\(likely) kbps)")
    }

    /// Herz-Modus: ab 4 Sternen gilt ein Track als "mit Herz".
    var isHearted: Bool { rating >= 4 }
}

/// Farbschema des ganzen Players (Hintergrund, Flächen, Knöpfe, Akzent).
nonisolated enum PlayerTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case paradise, oled, midnight, studio, violet, redAnthracite
    var id: String { rawValue }

    var label: String {
        switch self {
        case .paradise: "ParadiseHunter"
        case .oled: tr("OLED Schwarz", "OLED Black")
        case .midnight: "Midnight"
        case .studio: "Studio"
        case .violet: tr("Violett", "Violet")
        case .redAnthracite: tr("Rot & Anthrazit", "Red & Anthracite")
        }
    }

    var subtitle: String {
        switch self {
        case .paradise: tr("Fast Schwarz, Creme, Neon-Pink", "Near black, cream, neon pink")
        case .oled: tr("Reines Schwarz, Play-Knopf dunkelgrau", "Pure black, dark grey play button")
        case .midnight: tr("Dunkles Blaugrau, Cyan", "Dark blue-grey, cyan")
        case .studio: tr("Dunkelbraun, Knöpfe in Orange", "Dark brown, orange buttons")
        case .violet: tr("Aubergine, Violett", "Aubergine, violet")
        case .redAnthracite: tr("Bordeaux, Knöpfe in Anthrazit", "Bordeaux, anthracite buttons")
        }
    }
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
        case .sunset: tr("Magenta, Orange, Gelb", "Magenta, orange, yellow")
        case .classic: tr("Blau, Orange, Weiß (Rekordbox-Stil)", "Blue, orange, white (Rekordbox style)")
        case .neonNight: tr("Violett, Pink, Orange", "Violet, pink, orange")
        case .ocean: tr("Petrol, Pink, Weiß", "Teal, pink, white")
        case .mono: tr("Grau- und Cremetöne", "Grey and cream tones")
        case .aurora: tr("Petrol, Türkis, Mint", "Teal, turquoise, mint")
        case .deepSea: tr("Tiefblau, Blaugrün, Aqua", "Deep blue, blue-green, aqua")
        case .triad: tr("Magenta, Himmelblau, Limette", "Magenta, sky blue, lime")
        case .zest: tr("Grün, Bernstein, Limette", "Green, amber, lime")
        case .noir: tr("Weiß, Grau, Schwarz", "White, grey, black")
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
        case .stars: tr("Sterne (1–5)", "Stars (1–5)")
        case .heart: tr("Herz", "Heart")
        }
    }
}

nonisolated enum StartMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case beginning, seconds30, quarter
    var id: String { rawValue }
    var label: String {
        switch self {
        case .beginning: tr("Anfang", "Beginning")
        case .seconds30: tr("Nach 30 Sekunden", "After 30 seconds")
        case .quarter: tr("Bei 25 % der Laufzeit", "At 25 % of the duration")
        }
    }
}

/// Anordnung von Player und Trackliste im Querformat.
nonisolated enum LandscapeLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case sideBySide, stacked
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sideBySide: tr("Nebeneinander", "Side by side")
        case .stacked: tr("Übereinander", "Stacked")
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
    var playerTheme: PlayerTheme = .paradise
    var categories: [TrackCategory] = []
    /// Zuletzt geändert (für den Abgleich zwischen Geräten).
    var categoriesModified: Date?
    /// Abschnitts-Marker (BEAT, BREAK, DROP, OUTRO) in der Wellenform anzeigen.
    var showCuePoints = true
    var showBeatGrid = true
    var showPeakMarks = true
    /// Cue-Pads A–H im Player und Marker in der Wellenform.
    var showHotCues = true
    /// Pads A–D automatisch aus der Abschnittserkennung vorbelegen.
    var autoHotCues = true
    /// Gesetzte Cues auf Abschnitt, Takt oder Schlag einrasten.
    var snapHotCues = true
    /// Lautheitsausgleich beim Abspielen: jeder Track auf die Ziel-Lautheit (Datei bleibt unverändert).
    var normalizeLoudness = false
    /// Lautstärke der App (0…1), am Mac per Regler.
    var volume: Double = 1
    var landscapeLayout: LandscapeLayout = .sideBySide
    var swipeOnTitle = true
    /// Tempo aller Tracks ohne BPM-Tag vorab im Hintergrund messen (Standard: nur am Mac).
    var preloadBPM = Platform.isMac
    /// Wellenform und LUFS aller Tracks vorab im Hintergrund berechnen (Standard: nur am Mac).
    var preloadAnalysis = Platform.isMac
    /// Alle Tracks, die nur in iCloud liegen, nach dem Einlesen aufs Gerät laden.
    var preloadDownloads = false
    /// Bewertete Tracks nach dem Weiterspringen wieder auslagern (bleiben in iCloud).
    var evictAfterRating = false
    /// Nach dem Bewerten des laufenden Tracks automatisch zum nächsten springen.
    var nextAfterRating = false
    /// Vorhören: Dauer je Etappe in Sekunden, 0 = Etappe aus
    var previewIntro = 15
    var previewBreak = 15
    var previewDrop = 20

    init() {}

    enum CodingKeys: String, CodingKey {
        case minBPM, jumpBeats, pitchRange, startMode, autoPlayNext, ratingStyle, loudnessTarget, showLoudnessCurve, waveformPalette, playerTheme, categories, categoriesModified, showCuePoints, showBeatGrid, showPeakMarks, showHotCues, autoHotCues, snapHotCues, normalizeLoudness, volume, landscapeLayout, swipeOnTitle, preloadBPM, preloadAnalysis, preloadDownloads, evictAfterRating, nextAfterRating, previewIntro, previewBreak, previewDrop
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
        playerTheme = try c.decodeIfPresent(PlayerTheme.self, forKey: .playerTheme) ?? d.playerTheme
        categories = try c.decodeIfPresent([TrackCategory].self, forKey: .categories) ?? d.categories
        categoriesModified = try c.decodeIfPresent(Date.self, forKey: .categoriesModified)
        showCuePoints = try c.decodeIfPresent(Bool.self, forKey: .showCuePoints) ?? d.showCuePoints
        showBeatGrid = try c.decodeIfPresent(Bool.self, forKey: .showBeatGrid) ?? d.showBeatGrid
        showPeakMarks = try c.decodeIfPresent(Bool.self, forKey: .showPeakMarks) ?? d.showPeakMarks
        showHotCues = try c.decodeIfPresent(Bool.self, forKey: .showHotCues) ?? d.showHotCues
        autoHotCues = try c.decodeIfPresent(Bool.self, forKey: .autoHotCues) ?? d.autoHotCues
        snapHotCues = try c.decodeIfPresent(Bool.self, forKey: .snapHotCues) ?? d.snapHotCues
        normalizeLoudness = try c.decodeIfPresent(Bool.self, forKey: .normalizeLoudness) ?? d.normalizeLoudness
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? d.volume
        landscapeLayout = try c.decodeIfPresent(LandscapeLayout.self, forKey: .landscapeLayout) ?? d.landscapeLayout
        swipeOnTitle = try c.decodeIfPresent(Bool.self, forKey: .swipeOnTitle) ?? d.swipeOnTitle
        preloadBPM = try c.decodeIfPresent(Bool.self, forKey: .preloadBPM) ?? d.preloadBPM
        preloadAnalysis = try c.decodeIfPresent(Bool.self, forKey: .preloadAnalysis) ?? d.preloadAnalysis
        preloadDownloads = try c.decodeIfPresent(Bool.self, forKey: .preloadDownloads) ?? d.preloadDownloads
        evictAfterRating = try c.decodeIfPresent(Bool.self, forKey: .evictAfterRating) ?? d.evictAfterRating
        nextAfterRating = try c.decodeIfPresent(Bool.self, forKey: .nextAfterRating) ?? d.nextAfterRating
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
        case .all: tr("Alle", "All")
        case .unrated: tr("Neu", "New")
        case .rated: tr("Bewertet", "Rated")
        case .top: "4+"
        }
    }

    /// Im Herz-Modus gibt es nur Alle, Neu (ohne Herz) und Herz.
    static func cases(for style: RatingStyle) -> [TrackFilter] {
        style == .heart ? [.all, .unrated, .top] : allCases
    }

    /// Symbol für schmale Ansichten (iPhone quer); nil = Text behalten (z. B. „4+“).
    func symbol(for style: RatingStyle) -> String? {
        switch self {
        case .all: "music.note.list"
        case .unrated: "sparkles"
        case .rated: style == .heart ? "heart.fill" : "star.fill"
        case .top: style == .heart ? "heart.fill" : nil
        }
    }

    func label(for style: RatingStyle) -> String {
        guard style == .heart else { return label }
        switch self {
        case .all: return tr("Alle", "All")
        case .unrated: return tr("Neu", "New")
        case .rated, .top: return tr("Herz", "Heart")
        }
    }
}

nonisolated enum TrackSort: String, CaseIterable, Identifiable, Sendable {
    case name, bpm, camelot, harmonic, rating
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: "Name"
        case .bpm: "BPM"
        case .camelot: tr("Tonart", "Key")
        case .harmonic: tr("Passend zum laufenden Track", "Matching the current track")
        case .rating: tr("Bewertung", "Rating")
        }
    }
}

nonisolated enum LoadState: Equatable, Sendable {
    case idle, downloading, loading, ready, failed
}
