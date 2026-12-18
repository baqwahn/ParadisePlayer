import Foundation
import Observation

/// Zentrale App-Logik: Ordner, Trackliste, Auswahl, Bewertung, Papierkorb, Analyse.
@MainActor
@Observable
final class AppModel {
    let engine = AudioEngine()
    let store = LibraryStore()
    let folder = FolderAccess()

    var tracks: [Track] = []
    var currentID: Track.ID?
    var waveform: Waveform?
    /// Lautheitsverlauf und Peak-Positionen des aktuellen Tracks.
    var loudnessCurve: LoudnessResult?
    /// Hochaufgelöste Wellenform für die Zoom-Ansicht.
    var detailWaveform: DetailWaveform?
    /// Cover aus den Tags (verkleinert, JPEG), für Sperrbildschirm und Kontrollzentrum.
    var artworkData: Data?

    // Vorhören
    var previewMode = false {
        didSet { if oldValue != previewMode { previewModeChanged() } }
    }
    /// Aktuelle Etappe, nil = Vorhören aus oder für diesen Track pausiert
    var previewStage: PreviewStage?
    /// "Ganz hören" oder manuell gesprungen: Automatik für diesen Track angehalten
    var previewSuspended = false
    @ObservationIgnored var previewStageStart: Double = 0
    @ObservationIgnored var previewStageLength: Double = 15
    @ObservationIgnored var previewLastTarget: Double = 0
    @ObservationIgnored var previewTask: Task<Void, Never>?
    /// Automatisch erkannte Abschnitte (BEAT, BREAK, DROP, OUTRO) des aktuellen Tracks.
    var cuePoints: [CuePoint] = []
    /// In dieser Sitzung schon gespielte Tracks (für die Sortierung „Passend“).
    var playedIDs: Set<String> = []
    /// Abgleich zwischen Geräten (Datei im Musikordner)
    @ObservationIgnored var syncTask: Task<Void, Never>?
    @ObservationIgnored var isSyncing = false
    @ObservationIgnored var applyingRemoteSettings = false
    /// Suchbegriff für die Trackliste (Titel, Interpret, Notiz, Dateiname)
    var searchText = ""
    /// Zoomstufe der Wellenform (1 = ganzer Track, bis 32×).
    var waveformZoom: CGFloat = 1

    /// Nächste Zoomstufe: 1, 2, 4, 8, 16, 32.
    nonisolated static func zoomStep(_ zoom: CGFloat, in zoomIn: Bool) -> CGFloat {
        let level = log2(max(1, zoom))
        let next = zoomIn ? floor(level + 0.01) + 1 : ceil(level - 0.01) - 1
        return min(32, max(1, pow(2, next)))
    }
    /// Tastenkürzel „E“: Bearbeiten-Fenster für diesen Track öffnen.
    var editRequest: Track?
    /// Vorladen im Hintergrund (Tags, BPM): Fortschritt für die Anzeige über der Liste.
    var preloadProgress: (done: Int, total: Int, label: String)?
    @ObservationIgnored var preloadTask: Task<Void, Never>?
    /// Beatraster des aktuellen Tracks (nil = keine BPM oder noch nicht berechnet).
    var beatGrid: BeatGrid?
    @ObservationIgnored private var gridTask: Task<Void, Never>?
    @ObservationIgnored private var qualityTask: Task<Void, Never>?
    /// Rückgängig: letzte Aktionen und kurzer Hinweis unten im Bild.
    var undoStack: [UndoAction] = []
    var undoToast: String?
    @ObservationIgnored var undoToastTask: Task<Void, Never>?
    @ObservationIgnored var advanceAfterRatingTask: Task<Void, Never>?
    var loadState: LoadState = .idle
    var isScanning = false
    var errorMessage: String?
    var filter: TrackFilter = .all
    var categoryFilter: CategoryFilter = .any
    /// Unterordner des Musikordners (relative Pfade) und Ordner-Filter der Liste (nil = alle, "" = nur Hauptordner).
    var subfolders: [String] = []
    var folderFilter: String?
    /// „Neuer Ordner …“ wurde im Track-Menü gewählt: Eingabefenster für diesen Track zeigen.
    var newFolderRequest: [Track] = []
    /// „Neuer Ordner …“: Tracks hineinkopieren statt verschieben.
    var newFolderCopies = false
    /// Zuletzt gehörter Track, bleibt über einen Neustart erhalten (Markierung „hier aufgehört“).
    var lastPlayedID: String? = UserDefaults.standard.string(forKey: "lastPlayedID") {
        didSet { UserDefaults.standard.set(lastPlayedID, forKey: "lastPlayedID") }
    }
    /// Abspielposition des zuletzt gehörten Tracks (Sekunden), für das Fortsetzen nach dem Neustart.
    @ObservationIgnored var lastPlayedTime: Double = UserDefaults.standard.double(forKey: "lastPlayedTime") {
        didSet { UserDefaults.standard.set(lastPlayedTime, forKey: "lastPlayedTime") }
    }
    @ObservationIgnored private var didRestoreSession = false
    /// iCloud-Downloads: Tracks, deren Download angestoßen wurde, und Gesamtzahl für die Anzeige
    var downloadIDs: Set<String> = []
    var downloadTotal = 0
    @ObservationIgnored var downloadWatchTask: Task<Void, Never>?
    var showNewFolderPrompt = false
    var sort: TrackSort = .name

    var settings = AppSettings.load() {
        didSet {
            // Kategorien geändert: Zeitstempel setzen und mit anderen Geräten abgleichen
            if oldValue.categories != settings.categories && !applyingRemoteSettings {
                settings.categoriesModified = Date()
                scheduleSync()
            }
            settings.save()
            if oldValue.playerTheme != settings.playerTheme {
                // Passende Wellenform-Farben vorschlagen (lassen sich danach frei ändern)
                settings.waveformPalette = settings.playerTheme.suggestedPalette
            }
            if ThemeState.shared.theme != settings.playerTheme { ThemeState.shared.theme = settings.playerTheme }
            updateNormalization()
            engine.volume = Float(settings.volume)
            if settings.ratingStyle == .heart, filter == .rated { filter = .top }
            let range = settings.pitchRange
            if abs(engine.pitchPercent) > range {
                engine.pitchPercent = max(-range, min(range, engine.pitchPercent))
            }
        }
    }

    /// Fortschritt beim Export (erledigt, gesamt), nil wenn kein Export läuft.
    var exportProgress: (done: Int, total: Int)?

    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init() {
        engine.volume = Float(settings.volume)
        ThemeState.shared.theme = settings.playerTheme
        store.onUserChange = { [weak self] in self?.scheduleSync() }
        engine.onTrackFinished = { [weak self] in
            guard let self, self.settings.autoPlayNext else { return }
            self.next()
        }
        engine.onPlaybackChange = { [weak self] in
            self?.updateNowPlaying()
            self?.savePosition()
        }
        setupRemoteCommands()
    }

    // MARK: Abgeleitete Werte

    var currentTrack: Track? {
        guard let currentID else { return nil }
        return tracks.first { $0.id == currentID }
    }

    var currentInfo: TrackInfo? {
        currentID.map { store.info($0) }
    }

    var visibleTracks: [Track] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = tracks.filter { track in
            if let folderFilter, folderPath(of: track) != folderFilter { return false }
            let info = store.info(track.id)
            if !query.isEmpty {
                let haystack = [info.title ?? track.parsedTitle, info.artist ?? track.parsedArtist ?? "",
                                info.note ?? "", track.fileName].joined(separator: " ")
                // Alle Suchwörter müssen vorkommen, Groß-/Kleinschreibung und Akzente egal
                let words = query.split(separator: " ")
                guard words.allSatisfy({ haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil })
                else { return false }
            }
            switch categoryFilter {
            case .any: break
            case .none: if !info.categories.isEmpty { return false }
            case .category(let id): if !info.categories.contains(id) { return false }
            }
            let rating = info.rating
            if settings.ratingStyle == .heart {
                switch filter {
                case .all: return true
                case .unrated: return !info.isHearted
                case .rated, .top: return info.isHearted
                }
            }
            switch filter {
            case .all: return true
            case .unrated: return rating == 0
            case .rated: return rating > 0
            case .top: return rating >= 4
            }
        }
        switch sort {
        case .name:
            return filtered
        case .bpm:
            return filtered.sorted { (store.info($0.id).bpm ?? .infinity) < (store.info($1.id).bpm ?? .infinity) }
        case .camelot:
            return filtered.sorted { Camelot.sortKey(store.info($0.id).camelot) < Camelot.sortKey(store.info($1.id).camelot) }
        case .harmonic:
            return harmonicOrder(filtered)
        case .rating:
            return filtered.sorted { store.info($0.id).rating > store.info($1.id).rating }
        }
    }

    /// Sortierung „Passend zum laufenden Track“: laufender Track oben, dann nach Abstand auf dem
    /// Camelot-Rad, innerhalb gleichen Abstands nach ähnlichstem Tempo. Schon gespielte Tracks
    /// rutschen ans Ende, damit „Weiter“ nicht zwischen zwei passenden Tracks hin und her springt.
    private func harmonicOrder(_ list: [Track]) -> [Track] {
        guard let current = currentInfo, current.camelot != nil, let currentID else {
            return list.sorted { Camelot.sortKey(store.info($0.id).camelot) < Camelot.sortKey(store.info($1.id).camelot) }
        }
        let referenceBPM = current.bpm
        func rank(_ track: Track) -> (Int, Int, Double) {
            if track.id == currentID { return (0, 0, 0) }
            let info = store.info(track.id)
            let played = playedIDs.contains(track.id) ? 1 : 0
            let distance = Camelot.distance(current.camelot, info.camelot) ?? 99
            var tempo = Double.infinity
            if let a = referenceBPM, let b = info.bpm { tempo = abs(a - b) }
            return (1 + played, distance, tempo)
        }
        let ranks = Dictionary(list.map { ($0.id, rank($0)) }, uniquingKeysWith: { first, _ in first })
        return list.sorted { a, b in
            let x = ranks[a.id]!, y = ranks[b.id]!
            if x.0 != y.0 { return x.0 < y.0 }
            if x.1 != y.1 { return x.1 < y.1 }
            return x.2 < y.2
        }
    }

    func title(for track: Track) -> String {
        store.info(track.id).title ?? track.parsedTitle
    }

    func artist(for track: Track) -> String? {
        store.info(track.id).artist ?? track.parsedArtist
    }

    func isCompatibleWithCurrent(_ track: Track) -> Bool {
        guard track.id != currentID,
              let a = currentInfo?.camelot,
              let b = store.info(track.id).camelot else { return false }
        return Camelot.isCompatible(a, b)
    }

    /// Nächster Track in der aktuellen Liste (für die Vorschau unter dem Player).
    var upcomingTrack: Track? {
        if let current = currentTrack { return track(after: current) }
        return visibleTracks.first
    }

    var jumpSeconds: Double {
        if let bpm = currentInfo?.bpm, bpm > 0 { return Double(settings.jumpBeats) * 60 / bpm }
        return 10
    }

    var jumpLabel: String {
        currentInfo?.bpm != nil ? "\(settings.jumpBeats)" : "10s"
    }

    // MARK: Ordner

    func chooseFolder(_ url: URL) {
        stopPreload()
        do {
            try folder.select(url)
            loadTask?.cancel()
            engine.unload()
            tracks = []
            currentID = nil
            waveform = nil
            artworkData = nil
            detailWaveform = nil
            loudnessCurve = nil
            cuePoints = []
            beatGrid = nil
            loadState = .idle
            Task { await reload() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reloadIfNeeded() async {
        if tracks.isEmpty { await reload() }
        restoreLastSession()
    }

    /// Merkt sich die aktuelle Abspielposition (bei Play/Pause/Springen, beim Verlassen der App, jede Minute).
    func savePosition() {
        guard currentID != nil, engine.duration > 0 else { return }
        lastPlayedTime = engine.currentTime
    }

    /// Nach dem Start: zuletzt gehörten Track pausiert an der alten Stelle in den Player laden.
    private func restoreLastSession() {
        guard !didRestoreSession, currentID == nil, let id = lastPlayedID,
              let track = tracks.first(where: { $0.id == id }) else { return }
        didRestoreSession = true
        select(track, autoplay: false, resumeAt: lastPlayedTime)
    }

    func reload() async {
        guard let root = folder.rootURL, !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        do {
            tracks = try await Task.detached(priority: .userInitiated) {
                try ICloudFiles.scan(root: root)
            }.value
            readMissingQuality()
            startPreload()
            if settings.preloadDownloads { downloadTracks(tracks) }
            await refreshSubfolders()
            await syncNow()
        } catch {
            errorMessage = tr("Der Ordner konnte nicht gelesen werden: \(error.localizedDescription)", "The folder could not be read: \(error.localizedDescription)")
        }
    }

    // MARK: Wiedergabe

    func select(_ track: Track, autoplay: Bool = true, resumeAt: TimeInterval? = nil) {
        if let previous = currentID { playedIDs.insert(previous) }
        // „Nach dem Bewerten auslagern“: vorigen Track freigeben, wenn er bewertet wurde
        if currentTrack?.id != track.id { evictIfRated(currentTrack) }
        lastPlayedID = track.id
        // Lautheitsausgleich schon vor dem Abspielen setzen (falls LUFS bekannt)
        updateNormalization(for: track.id)
        loadTask?.cancel()
        previewTask?.cancel()
        previewStage = nil
        previewSuspended = false
        engine.unload()
        currentID = track.id
        waveform = nil
        artworkData = nil
        detailWaveform = nil
        loudnessCurve = nil
        cuePoints = []
        beatGrid = nil
        loadState = track.isDownloaded ? .loading : .downloading

        let url = track.url
        let id = track.id
        loadTask = Task {
            do {
                try await ICloudFiles.ensureDownloaded(url)
                try Task.checkCancellation()
                markDownloaded(id)
                loadState = .loading
                await engine.activateSessionIfNeeded()
                // Lokale Kopie abspielen (unabhängig von iCloud), bei Fehler direkt vom Original
                let playURL = (try? await Task.detached(priority: .userInitiated) {
                    try ICloudFiles.localPlaybackCopy(of: url)
                }.value) ?? url
                try Task.checkCancellation()
                try engine.load(url: playURL)
                engine.seek(to: resumeAt.map { min($0, max(0, engine.duration - 1)) } ?? startTime(duration: engine.duration))
                if autoplay { engine.play() }
                loadState = .ready
                if previewMode { startPreview(for: id) }
                prefetch(after: id)
                loadArtwork(id: id, url: playURL)
                // Analysen erst starten, wenn die Wiedergabe stabil läuft
                try await Task.sleep(for: .seconds(1.5))
                await analyze(id: id, url: playURL)
            } catch is CancellationError {
                // Track wurde gewechselt
            } catch {
                guard currentID == id else { return }
                loadState = .failed
                errorMessage = tr("„\(track.fileName)“ konnte nicht geladen werden: \(error.localizedDescription)", "“\(track.fileName)” could not be loaded: \(error.localizedDescription)")
            }
        }
    }

    func togglePlay() {
        if engine.isLoaded {
            engine.togglePlay()
        } else if let track = currentTrack ?? visibleTracks.first {
            select(track)
        }
    }

    func next() {
        guard let current = currentTrack else {
            if let first = visibleTracks.first { select(first) }
            return
        }
        if let following = track(after: current) { select(following) }
    }

    func previous() {
        if engine.currentTime > 3 {
            engine.seek(to: 0)
            return
        }
        guard let current = currentTrack, let before = track(before: current) else { return }
        select(before)
    }

    func jump(forward: Bool) {
        suspendPreviewForManualControl()
        engine.seek(to: engine.currentTime + (forward ? jumpSeconds : -jumpSeconds))
    }

    /// Springen per Wellenform (Tippen/Wischen): hält das Vorhören für diesen Track an.
    func userSeek(to time: TimeInterval) {
        suspendPreviewForManualControl()
        engine.seek(to: time)
    }

    // MARK: Lautheitsausgleich

    /// Ausgleich in dB, der für den Track gelten würde: Ziel minus gemessene Lautheit.
    /// Anheben höchstens so weit, dass der True Peak unter −1 dBTP bleibt (kein Übersteuern).
    func normalizationGain(for id: String?) -> Double? {
        guard let id else { return nil }
        let info = store.info(id)
        guard let lufs = info.lufs else { return nil }
        var delta = settings.loudnessTarget - lufs
        if delta > 0 {
            let headroom = max(0, -1 - (info.truePeak ?? -1))
            delta = min(delta, headroom)
        }
        return delta
    }

    /// Setzt den Ausgleich in der Wiedergabe (0, wenn ausgeschaltet oder LUFS unbekannt).
    func updateNormalization(for id: String? = nil) {
        let target = id ?? currentID
        let gain = settings.normalizeLoudness ? (normalizationGain(for: target) ?? 0) : 0
        engine.normalizationDB = Float(gain)
    }

    // MARK: Tags bearbeiten

    /// Übernimmt von Hand korrigierte Werte. Nur geänderte Felder werden als "bearbeitet" markiert.
    func applyEdits(for track: Track, title: String, artist: String, bpm: Double?, camelot: String?, note: String) {
        let before = store.info(track.id)
        let oldTitle = before.title ?? track.parsedTitle
        let oldArtist = before.artist ?? track.parsedArtist ?? ""
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)

        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        store.update(track.id) { info in
            info.note = n.isEmpty ? nil : n
            if t != oldTitle {
                info.title = t.isEmpty ? nil : t
                info.titleEdited = !t.isEmpty
            }
            if a != oldArtist {
                info.artist = a.isEmpty ? nil : a
                info.artistEdited = !a.isEmpty
            }
            if bpm.map({ abs($0 - (before.bpm ?? -1)) > 0.001 }) ?? (before.bpm != nil) {
                info.bpm = bpm
                info.bpmEdited = bpm != nil
                if bpm == nil { info.bpmFromTag = false }
            }
            if camelot != before.camelot {
                info.camelot = camelot
                info.keyEdited = true
            }
        }
        if bpm == nil, before.bpm != nil, let url = tracks.first(where: { $0.id == track.id })?.url {
            // BPM gelöscht: neu analysieren
            Task { await redetectBPM(id: track.id, url: url) }
        }
        if currentID == track.id {
            updateCuePoints()
            updateNowPlaying()
        }
    }

    /// Verwirft alle Korrekturen und liest die Tags der Datei neu.
    func resetEdits(for track: Track) {
        store.update(track.id) { info in
            info.titleEdited = false
            info.artistEdited = false
            info.keyEdited = false
            if info.bpmEdited { info.bpm = nil; info.bpmFromTag = false }
            info.bpmEdited = false
            info.title = nil
            info.artist = nil
            info.camelot = nil
        }
        let id = track.id
        let url = track.url
        Task {
            let tags = await MetadataReader.read(url: url)
            store.update(id) { info in
                info.title = tags.title
                info.artist = tags.artist
                info.camelot = tags.camelot
                if let bpm = tags.bpm { info.bpm = bpm; info.bpmFromTag = true }
                info.tagsVersion = MetadataReader.version
            }
            if store.info(id).bpm == nil { await redetectBPM(id: id, url: url) }
            if currentID == id {
                updateCuePoints()
                updateNowPlaying()
            }
        }
    }

    private func redetectBPM(id: String, url: URL) async {
        let minBPM = settings.minBPM
        let bpm: Double? = await Task.detached(priority: .background) {
            try? BPMDetector.detect(url: url, minBPM: minBPM)
        }.value
        guard let bpm, !store.info(id).bpmEdited else { return }
        store.update(id) { $0.bpm = bpm; $0.bpmFromTag = false }
        if currentID == id {
            updateCuePoints()
            updateNowPlaying()
        }
    }

    // MARK: Bewerten und Aussortieren

    /// Bewertet den aktuellen Track. Erneutes Tippen auf denselben Stern entfernt die Bewertung.
    /// Mit „Nach dem Bewerten weiter“ springt die App danach zum nächsten Track.
    func rate(_ stars: Int) {
        guard let current = currentTrack else { return }
        let newValue = store.info(current.id).rating == stars ? 0 : stars
        store.update(current.id) { $0.rating = newValue }
        advanceAfterRating(current, rating: newValue)
    }

    func setRating(_ stars: Int, for track: Track) {
        store.update(track.id) { $0.rating = stars }
        advanceAfterRating(track, rating: stars)
    }

    /// Springt kurz nach dem Bewerten des laufenden Tracks weiter (wenn eingeschaltet).
    /// Die kleine Pause lässt die Bewertung sichtbar werden; Entfernen der Bewertung springt nicht.
    func advanceAfterRating(_ track: Track, rating: Int) {
        advanceAfterRatingTask?.cancel()
        guard settings.nextAfterRating, rating > 0, track.id == currentID else { return }
        advanceAfterRatingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, self.currentID == track.id else { return }
            self.next()
        }
    }

    /// Herz-Modus: Herz an (= 5) oder aus (= 0). Kein "Nein", der Track bleibt in der Liste.
    func toggleHeart() {
        if let current = currentTrack { toggleHeart(for: current) }
    }

    func toggleHeart(for track: Track) {
        let hearted = store.info(track.id).isHearted
        store.update(track.id) { $0.rating = hearted ? 0 : 5 }
        advanceAfterRating(track, rating: hearted ? 0 : 5)
    }

    func trashCurrent() {
        if let current = currentTrack { trash(current) }
    }

    /// Verschiebt den Track in "_Papierkorb" und springt beim aktuellen Track weiter.
    func trash(_ track: Track) {
        guard let root = folder.rootURL else { return }
        let isCurrent = track.id == currentID
        let following = isCurrent ? self.track(after: track) : nil
        if isCurrent {
            loadTask?.cancel()
            engine.unload()
        }
        let info = store.info(track.id)
        let index = tracks.firstIndex { $0.id == track.id } ?? tracks.count
        do {
            let trashURL = try ICloudFiles.moveToTrash(track.url, root: root)
            tracks.removeAll { $0.id == track.id }
            store.remove(track.id)
            registerUndo(.trash(track: track, trashURL: trashURL, info: info, index: index, wasCurrent: isCurrent))
            if isCurrent {
                currentID = nil
                waveform = nil
                artworkData = nil
                detailWaveform = nil
                loudnessCurve = nil
                cuePoints = []
                beatGrid = nil
                loadState = .idle
                if let following { select(following) }
            }
        } catch {
            errorMessage = tr("Verschieben in den Papierkorb fehlgeschlagen: \(error.localizedDescription)", "Moving to the trash failed: \(error.localizedDescription)")
        }
    }

    // MARK: Abschnitte

    /// Erkennt die Abschnitte neu (nach Wellenform oder BPM-Analyse).
    func updateCuePoints() {
        guard let waveform, engine.duration > 0 else {
            cuePoints = []
            beatGrid = nil
            return
        }
        let duration = engine.duration
        let bpm = currentInfo?.bpm
        let cues = SectionDetector.detect(waveform: waveform, duration: duration, bpm: bpm)
        cuePoints = cues

        // Beatraster im Hintergrund, danach die Abschnitte auf seine Takte einrasten
        gridTask?.cancel()
        guard let bpm, let detail = detailWaveform, detail.count > 1, let id = currentID else {
            beatGrid = nil
            return
        }
        let anchors = cues.map { (time: $0.time, isStart: $0.kind == .beatIn || $0.kind == .drop) }
        gridTask = Task { [weak self] in
            let grid = await Task.detached(priority: .utility) {
                BeatGridDetector.detect(detail: detail, bpm: bpm, anchors: anchors)
            }.value
            guard let self, !Task.isCancelled, self.currentID == id else { return }
            self.beatGrid = grid
            if let grid {
                self.cuePoints = cues.map {
                    CuePoint(time: min(max(0, grid.nearestBar(to: $0.time)), duration), kind: $0.kind)
                }
            }
        }
    }

    /// Springt zum nächsten bzw. vorherigen Abschnitt.
    func jumpToSection(forward: Bool) {
        suspendPreviewForManualControl()
        let now = engine.currentTime
        if forward {
            if let next = cuePoints.first(where: { $0.time > now + 0.5 }) {
                engine.seek(to: next.time)
            }
        } else {
            // Kurz nach einem Marker zum davor springen, sonst zum letzten
            let previous = cuePoints.last(where: { $0.time < now - 1.5 })
            engine.seek(to: previous?.time ?? 0)
        }
    }

    // MARK: Kategorien

    func categories(of track: Track) -> [TrackCategory] {
        let ids = store.info(track.id).categories
        return settings.categories.filter { ids.contains($0.id) }
    }

    func toggleCategory(_ id: UUID, for track: Track) {
        store.update(track.id) { info in
            if let i = info.categories.firstIndex(of: id) {
                info.categories.remove(at: i)
            } else {
                info.categories.append(id)
            }
        }
    }

    func trackCount(in categoryID: UUID) -> Int {
        tracks.filter { store.info($0.id).categories.contains(categoryID) }.count
    }

    func addCategory(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Erste noch nicht vergebene Farbe, sonst reihum
        let used = Set(settings.categories.map(\.colorIndex))
        let color = (0..<TrackCategory.colorCount).first { !used.contains($0) }
            ?? settings.categories.count % TrackCategory.colorCount
        settings.categories.append(TrackCategory(name: trimmed, colorIndex: color))
    }

    func deleteCategory(_ id: UUID) {
        settings.categories.removeAll { $0.id == id }
        store.removeCategory(id)
        if categoryFilter == .category(id) { categoryFilter = .any }
    }

    /// Tracks mit mindestens einer Kategorie.
    var categoryExportCandidates: [Track] {
        tracks.filter { !categories(of: $0).isEmpty }
    }

    /// Legt jeden Track in „_Auswahl/<Kategorie>“ ab, bei mehreren Kategorien in jeden Ordner.
    /// Beim Verschieben wird in alle bis auf den letzten Ordner kopiert und in den letzten verschoben.
    func exportCategories(move: Bool) async -> String {
        guard let root = folder.rootURL else { return tr("Kein Ordner gewählt.", "No folder selected.") }
        let candidates = categoryExportCandidates
        guard !candidates.isEmpty else { return tr("Keine Tracks mit Kategorie.", "No tracks with a category.") }

        var done = 0, skipped = 0, failed = 0
        var tagStats = TagExportStats()
        exportProgress = (0, candidates.count)
        defer { exportProgress = nil }

        for (i, track) in candidates.enumerated() {
            let trackCategories = categories(of: track)
            if move && track.id == currentID {
                loadTask?.cancel()
                engine.unload()
                currentID = nil
                waveform = nil
                artworkData = nil
                detailWaveform = nil
                loudnessCurve = nil
                cuePoints = []
                beatGrid = nil
                loadState = .idle
            }
            do {
                try await ICloudFiles.ensureDownloaded(track.url)
                let url = track.url
                let edits = TagEdits(info: store.info(track.id))
                var moved = false
                for (k, category) in trackCategories.enumerated() {
                    let doMove = move && k == trackCategories.count - 1
                    let folderName = ICloudFiles.safeFolderName(category.name)
                    let (result, tagOutcome) = try await Task.detached(priority: .userInitiated) {
                        let result = try ICloudFiles.export(url, root: root, move: doMove, subfolder: folderName)
                        return (result, await TagWriter.apply(edits, to: result.url))
                    }.value
                    tagStats.count(tagOutcome)
                    switch result {
                    case .done:
                        done += 1
                        if doMove { moved = true }
                    case .alreadyThere:
                        skipped += 1
                    }
                }
                if moved {
                    tracks.removeAll { $0.id == track.id }
                    store.remove(track.id)
                }
            } catch {
                failed += 1
            }
            exportProgress = (i + 1, candidates.count)
        }

        var parts = [move ? tr("\(done) Dateien verschoben/kopiert", "\(done) files moved/copied") : tr("\(done) Dateien kopiert", "\(done) files copied")]
        if skipped > 0 { parts.append(tr("\(skipped) schon vorhanden", "\(skipped) already there")) }
        if failed > 0 { parts.append(tr("\(failed) fehlgeschlagen", "\(failed) failed")) }
        return parts.joined(separator: ", ") + "." + tagStats.summary
    }

    // MARK: Export

    /// Herz-Modus: alle Tracks mit Herz. Sterne-Modus: alle Tracks mit 5 Sternen.
    var exportCandidates: [Track] {
        tracks.filter { track in
            let info = store.info(track.id)
            return settings.ratingStyle == .heart ? info.isHearted : info.rating == 5
        }
    }

    /// Kopiert oder verschiebt die Auswahl in den Unterordner "_Auswahl".
    /// Nicht geladene iCloud-Dateien werden vorher heruntergeladen.
    func exportSelection(move: Bool) async -> String {
        guard let root = folder.rootURL else { return tr("Kein Ordner gewählt.", "No folder selected.") }
        let candidates = exportCandidates
        guard !candidates.isEmpty else { return tr("Keine Tracks zum Exportieren.", "No tracks to export.") }

        var done = 0, skipped = 0, failed = 0
        var tagStats = TagExportStats()
        exportProgress = (0, candidates.count)
        defer { exportProgress = nil }

        for (i, track) in candidates.enumerated() {
            if move && track.id == currentID {
                loadTask?.cancel()
                engine.unload()
                currentID = nil
                waveform = nil
                artworkData = nil
                detailWaveform = nil
                loudnessCurve = nil
                cuePoints = []
                beatGrid = nil
                loadState = .idle
            }
            do {
                try await ICloudFiles.ensureDownloaded(track.url)
                let url = track.url
                let edits = TagEdits(info: store.info(track.id))
                let (result, tagOutcome) = try await Task.detached(priority: .userInitiated) {
                    let result = try ICloudFiles.export(url, root: root, move: move)
                    return (result, await TagWriter.apply(edits, to: result.url))
                }.value
                tagStats.count(tagOutcome)
                switch result {
                case .done:
                    done += 1
                    if move {
                        tracks.removeAll { $0.id == track.id }
                        store.remove(track.id)
                    }
                case .alreadyThere:
                    skipped += 1
                }
            } catch {
                failed += 1
            }
            exportProgress = (i + 1, candidates.count)
        }

        var parts = [move ? tr("\(done) verschoben", "\(done) moved") : tr("\(done) kopiert", "\(done) copied")]
        if skipped > 0 { parts.append(tr("\(skipped) schon vorhanden", "\(skipped) already there")) }
        if failed > 0 { parts.append(tr("\(failed) fehlgeschlagen", "\(failed) failed")) }
        return parts.joined(separator: ", ") + "." + tagStats.summary
    }

    func emptyTrash() -> String {
        guard let root = folder.rootURL else { return tr("Kein Ordner gewählt.", "No folder selected.") }
        let count = ICloudFiles.emptyTrash(root: root)
        return count == 0 ? tr("Der Papierkorb ist leer.", "The trash is empty.") : tr("\(count) Dateien endgültig gelöscht.", "\(count) files permanently deleted.")
    }

    // MARK: Intern

    func track(after track: Track) -> Track? {
        let list = visibleTracks
        guard let i = list.firstIndex(where: { $0.id == track.id }), i + 1 < list.count else { return nil }
        return list[i + 1]
    }

    private func track(before track: Track) -> Track? {
        let list = visibleTracks
        guard let i = list.firstIndex(where: { $0.id == track.id }), i > 0 else { return nil }
        return list[i - 1]
    }

    private func startTime(duration: TimeInterval) -> TimeInterval {
        switch settings.startMode {
        case .beginning: return 0
        case .seconds30: return duration > 60 ? 30 : 0
        case .quarter: return duration * 0.25
        }
    }

    private func markDownloaded(_ id: String) {
        if let i = tracks.firstIndex(where: { $0.id == id }) { tracks[i].isDownloaded = true }
    }

    private func prefetch(after id: String) {
        let list = visibleTracks
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        let upcoming = list.dropFirst(i + 1).prefix(2).filter { !$0.isDownloaded }.map(\.url)
        ICloudFiles.prefetch(Array(upcoming))
    }

    /// Liest Format, Bitrate und Samplerate aller geladenen Tracks im Hintergrund (nur Dateikopf).
    /// Tracks, die nur in iCloud liegen, bekommen die Angaben beim ersten Abspielen.
    func readMissingQuality() {
        qualityTask?.cancel()
        let todo = tracks
            .filter { $0.isDownloaded && store.info($0.id).qualityVersion < AudioQualityReader.version }
            .map { (id: $0.id, url: $0.url) }
        guard !todo.isEmpty else { return }
        qualityTask = Task { [weak self] in
            for start in stride(from: 0, to: todo.count, by: 25) {
                let part = Array(todo[start..<min(start + 25, todo.count)])
                let results = await Task.detached(priority: .background) {
                    part.map { (id: $0.id, quality: AudioQualityReader.read(url: $0.url)) }
                }.value
                guard let self, !Task.isCancelled else { return }
                for result in results {
                    self.store.update(result.id) {
                        $0.quality = result.quality
                        $0.qualityVersion = AudioQualityReader.version
                    }
                }
            }
        }
    }

    /// Tags lesen, Wellenform berechnen, BPM analysieren, falls kein Tag vorhanden.
    private func analyze(id: String, url: URL) async {
        if store.info(id).qualityVersion < AudioQualityReader.version {
            let quality = await Task.detached(priority: .utility) { AudioQualityReader.read(url: url) }.value
            store.update(id) {
                $0.quality = quality
                $0.qualityVersion = AudioQualityReader.version
            }
        }
        if store.info(id).tagsVersion < MetadataReader.version {
            let tags = await MetadataReader.read(url: url)
            store.update(id) { info in
                if let title = tags.title, !info.titleEdited { info.title = title }
                if let artist = tags.artist, !info.artistEdited { info.artist = artist }
                if let bpm = tags.bpm, !info.bpmEdited { info.bpm = bpm; info.bpmFromTag = true }
                if let key = tags.camelot, !info.keyEdited { info.camelot = key }
                info.tagsVersion = MetadataReader.version
            }
            if currentID == id { updateNowPlaying() }
        }

        let key = WaveformGenerator.cacheKey(id: id, size: tracks.first { $0.id == id }?.fileSize)
        let generatedPair: (Waveform, DetailWaveform?)? = await Task.detached(priority: .utility) {
            try? WaveformGenerator.loadOrGenerate(url: url, cacheKey: key)
        }.value
        let generated = generatedPair?.0
        if currentID == id {
            waveform = generated
            detailWaveform = generatedPair?.1
            updateCuePoints()
        }

        // Lautheit inkl. Verlauf: aus dem Cache oder neu messen
        guard currentID == id else { return }
        let loudness: LoudnessResult? = await Task.detached(priority: .background) {
            try? LoudnessAnalyzer.loadOrAnalyze(url: url, cacheKey: key)
        }.value
        if let loudness {
            store.update(id) {
                $0.lufs = loudness.integratedLUFS
                $0.truePeak = loudness.truePeakDB
            }
            if currentID == id {
                loudnessCurve = loudness
                updateNormalization()
            }
        }

        // Höhen prüfen: erkennt hochgerechnete MP3s ("Fake-320") und aus MP3 umgewandelte WAV/FLAC
        if store.info(id).spectrumVersion < SpectrumAnalyzer.version, currentID == id {
            let check: SpectrumCheck? = await Task.detached(priority: .background) {
                try? SpectrumAnalyzer.analyze(url: url)
            }.value
            store.update(id) {
                $0.spectrum = check
                $0.spectrumVersion = SpectrumAnalyzer.version
            }
        }

        if store.info(id).bpm == nil {
            let minBPM = settings.minBPM
            let bpm: Double? = await Task.detached(priority: .background) {
                try? BPMDetector.detect(url: url, minBPM: minBPM)
            }.value
            if let bpm, !store.info(id).bpmEdited {
                store.update(id) { $0.bpm = bpm; $0.bpmFromTag = false }
                if currentID == id { updateCuePoints() }
                if currentID == id { updateNowPlaying() }
            }
        }
    }
}

/// Zählt beim Export, wie viele Korrekturen in Dateien geschrieben wurden.
private struct TagExportStats {
    var written = 0, unsupported = 0, failed = 0

    mutating func count(_ outcome: TagWriter.Outcome) {
        switch outcome {
        case .written: written += 1
        case .unsupported: unsupported += 1
        case .failed: failed += 1
        case .unchanged: break
        }
    }

    var summary: String {
        var parts: [String] = []
        if written > 0 {
            parts.append(written == 1
                ? tr("Tags und Bewertung in 1 Datei geschrieben", "Tags and rating written to 1 file")
                : tr("Tags und Bewertungen in \(written) Dateien geschrieben", "Tags and ratings written to \(written) files"))
        }
        if unsupported > 0 { parts.append(tr("\(unsupported) ohne Tags (nur MP3 und M4A möglich)", "\(unsupported) without tags (MP3 and M4A only)")) }
        if failed > 0 { parts.append(tr("\(failed) Tags nicht geschrieben", "\(failed) tags not written")) }
        return parts.isEmpty ? "" : "\n" + parts.joined(separator: ", ") + "."
    }
}
