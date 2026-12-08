import Foundation

/// Abgleich zwischen Geräten ohne Anmeldung und ohne Server:
/// Bewertungen, Notizen, Kategorien und Tag-Korrekturen liegen zusätzlich in der Datei
/// „_ParadisePlayer-Daten.json“ im Musikordner. Liegt der Ordner in iCloud Drive (oder Dropbox …),
/// wandert sie automatisch auf alle Geräte. Pro Track gewinnt die jüngere Änderung.

// MARK: - Datenformat

/// Die vom Nutzer gesetzten Angaben eines Tracks (ohne Messwerte wie LUFS oder Qualität).
nonisolated struct SyncedTrack: Codable, Sendable, Equatable {
    var modified: Date
    var rating: Int
    var note: String?
    var categories: [UUID]
    var title: String?
    var artist: String?
    var bpm: Double?
    var camelot: String?
    var titleEdited: Bool
    var artistEdited: Bool
    var bpmEdited: Bool
    var keyEdited: Bool
    /// Optional, damit ältere Abgleich-Dateien weiter lesbar sind.
    var hotCues: [HotCue]?
    var hiddenAutoCues: [Int]?

    init(_ info: TrackInfo, modified: Date) {
        self.modified = modified
        rating = info.rating
        note = info.note
        categories = info.categories
        titleEdited = info.titleEdited
        artistEdited = info.artistEdited
        bpmEdited = info.bpmEdited
        keyEdited = info.keyEdited
        // Korrigierte Werte nur übertragen, wenn sie von Hand gesetzt wurden
        title = info.titleEdited ? info.title : nil
        artist = info.artistEdited ? info.artist : nil
        bpm = info.bpmEdited ? info.bpm : nil
        camelot = info.keyEdited ? info.camelot : nil
        hotCues = info.hotCues.isEmpty ? nil : info.hotCues
        hiddenAutoCues = info.hiddenAutoCues.isEmpty ? nil : info.hiddenAutoCues
    }

    /// Gleiche Nutzerdaten (Zeitstempel egal)?
    func sameData(as other: SyncedTrack) -> Bool {
        var a = self, b = other
        a.modified = .distantPast
        b.modified = .distantPast
        return a == b
    }

    /// Übernimmt die Angaben in die lokalen Infos. Messwerte (LUFS, Qualität …) bleiben.
    func apply(to info: inout TrackInfo) {
        info.rating = rating
        info.note = note
        info.categories = categories
        if titleEdited { info.title = title; info.titleEdited = true }
        else if info.titleEdited { info.titleEdited = false; info.tagsVersion = 0 }
        if artistEdited { info.artist = artist; info.artistEdited = true }
        else if info.artistEdited { info.artistEdited = false; info.tagsVersion = 0 }
        if bpmEdited { info.bpm = bpm; info.bpmEdited = true }
        else if info.bpmEdited { info.bpmEdited = false; info.bpm = nil; info.tagsVersion = 0 }
        if keyEdited { info.camelot = camelot; info.keyEdited = true }
        else if info.keyEdited { info.keyEdited = false; info.tagsVersion = 0 }
        info.hotCues = hotCues ?? []
        info.hiddenAutoCues = hiddenAutoCues ?? []
        info.userModified = modified
    }
}

extension TrackInfo {
    /// Hat der Nutzer irgendetwas gesetzt? Sonst muss der Track nicht abgeglichen werden.
    nonisolated var hasUserData: Bool {
        rating > 0 || note != nil || !categories.isEmpty || hasEdits || !hotCues.isEmpty || !hiddenAutoCues.isEmpty
    }
}

nonisolated struct SyncFile: Codable, Sendable, Equatable {
    var version = 1
    var tracks: [String: SyncedTrack] = [:]
    var categories: [TrackCategory]?
    var categoriesModified: Date?

    /// Führt zwei Stände zusammen: pro Track und für die Kategorien gewinnt der jüngere.
    mutating func merge(_ other: SyncFile) {
        for (id, track) in other.tracks {
            if let mine = tracks[id], mine.modified >= track.modified { continue }
            tracks[id] = track
        }
        if let theirs = other.categories,
           (other.categoriesModified ?? .distantPast) > (categoriesModified ?? .distantPast) {
            categories = theirs
            categoriesModified = other.categoriesModified
        }
    }
}

// MARK: - Datei lesen und schreiben

nonisolated enum SyncStorage {
    static let fileName = "_ParadisePlayer-Daten.json"

    static func url(root: URL) -> URL { root.appendingPathComponent(fileName) }

    /// Liest die Datei. Gab es gleichzeitige Änderungen auf mehreren Geräten (iCloud-Konflikt),
    /// werden alle Fassungen zusammengeführt und der Konflikt aufgelöst.
    static func read(root: URL) -> SyncFile? {
        let fileURL = url(root: root)
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return nil }
        var result: SyncFile?
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: fileURL, options: [], error: &coordError) { u in
            if let data = try? Data(contentsOf: u) {
                result = try? JSONDecoder().decode(SyncFile.self, from: data)
            }
        }
        if let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: fileURL), !conflicts.isEmpty {
            var merged = result ?? SyncFile()
            for version in conflicts {
                if let data = try? Data(contentsOf: version.url),
                   let other = try? JSONDecoder().decode(SyncFile.self, from: data) {
                    merged.merge(other)
                }
                version.isResolved = true
            }
            try? NSFileVersion.removeOtherVersionsOfItem(at: fileURL)
            result = merged
        }
        return result
    }

    static func write(_ file: SyncFile, root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(file)
        var coordError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url(root: root), options: .forReplacing, error: &coordError) { u in
            do { try data.write(to: u, options: .atomic) } catch { writeError = error }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
    }
}

// MARK: - App

extension AppModel {

    /// Nach lokalen Änderungen kurz warten (mehrere Klicks sammeln), dann abgleichen.
    func scheduleSync() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// Liest den Stand der anderen Geräte, übernimmt Neueres und schreibt den gemeinsamen Stand zurück.
    func syncNow() async {
        guard let root = folder.rootURL, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        // Auf dem iPhone liegt die Datei evtl. nur in iCloud: kurz laden (falls vorhanden)
        let fileURL = SyncStorage.url(root: root)
        try? await ICloudFiles.ensureDownloaded(fileURL, timeout: .seconds(20))

        let remote = await Task.detached(priority: .utility) { SyncStorage.read(root: root) }.value ?? SyncFile()

        // Daten aus der Zeit vor dem Abgleich haben keinen Zeitstempel: gelten als „sehr alt“,
        // werden aber mitgenommen und nicht von gleich alten Daten anderer Geräte überschrieben.
        let legacy = Date(timeIntervalSince1970: 1)
        func stamp(_ info: TrackInfo) -> Date? {
            info.userModified ?? (info.hasUserData ? legacy : nil)
        }

        // 1. Neueres von anderen Geräten übernehmen
        for (id, theirs) in remote.tracks {
            let local = store.info(id)
            if (stamp(local) ?? .distantPast) < theirs.modified {
                store.applyRemote(id) { theirs.apply(to: &$0) }
            }
        }
        if let categories = remote.categories,
           (remote.categoriesModified ?? .distantPast) > (settings.categoriesModified ?? .distantPast) {
            applyingRemoteSettings = true
            settings.categories = categories
            settings.categoriesModified = remote.categoriesModified
            applyingRemoteSettings = false
        }

        // 2. Eigenen Stand zusammenstellen und mit dem gelesenen zusammenführen
        var local = SyncFile()
        for (id, info) in store.infos {
            guard let modified = stamp(info), info.hasUserData || remote.tracks[id] != nil else { continue }
            local.tracks[id] = SyncedTrack(info, modified: modified)
        }
        local.categories = settings.categories
        local.categoriesModified = settings.categoriesModified

        var merged = remote
        merged.merge(local)
        guard merged != remote else { return }
        let toWrite = merged
        await Task.detached(priority: .utility) { try? SyncStorage.write(toWrite, root: root) }.value
    }
}
