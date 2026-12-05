import Foundation
import Observation

/// Speichert Bewertungen, BPM und Tonart pro Track lokal in der App (library.json).
@MainActor
@Observable
final class LibraryStore {
    private(set) var infos: [String: TrackInfo] = [:]

    private let fileURL: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// Wird nach Änderungen des Nutzers aufgerufen (Abgleich mit anderen Geräten anstoßen).
    @ObservationIgnored var onUserChange: (() -> Void)?

    init() {
        let dir = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appending(path: "library.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: TrackInfo].self, from: data) {
            infos = decoded
            // Reparatur: Pfade mit doppeltem Schrägstrich ("News//Track.mp3") aus einer frühen Version
            for key in infos.keys where key.contains("//") {
                var fixed = key
                while fixed.contains("//") { fixed = fixed.replacingOccurrences(of: "//", with: "/") }
                if infos[fixed] == nil { infos[fixed] = infos[key] }
                infos[key] = nil
            }
        }
    }

    func info(_ id: String) -> TrackInfo {
        infos[id] ?? TrackInfo()
    }

    func update(_ id: String, _ change: (inout TrackInfo) -> Void) {
        let before = info(id)
        var info = before
        change(&info)
        // Hat sich etwas geändert, das der Nutzer gesetzt hat? Dann Zeitstempel für den Abgleich.
        let userChanged = !SyncedTrack(before, modified: .distantPast)
            .sameData(as: SyncedTrack(info, modified: .distantPast))
        if userChanged { info.userModified = Date() }
        infos[id] = info
        scheduleSave()
        if userChanged { onUserChange?() }
    }

    /// Übernimmt einen Stand von einem anderen Gerät (ohne neuen Zeitstempel).
    func applyRemote(_ id: String, _ change: (inout TrackInfo) -> Void) {
        var info = info(id)
        change(&info)
        infos[id] = info
        scheduleSave()
    }

    /// Entfernt eine gelöschte Kategorie bei allen Tracks.
    func removeCategory(_ categoryID: UUID) {
        for (key, var info) in infos where info.categories.contains(categoryID) {
            info.categories.removeAll { $0 == categoryID }
            info.userModified = Date()
            infos[key] = info
        }
        scheduleSave()
        onUserChange?()
    }

    /// Setzt gespeicherte Infos wieder ein (Rückgängig nach Papierkorb).
    func restore(_ id: String, _ info: TrackInfo) {
        var info = info
        info.userModified = Date()
        infos[id] = info
        scheduleSave()
        onUserChange?()
    }

    func remove(_ id: String) {
        infos[id] = nil
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(infos) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
