import Foundation

/// Rückgängig machbare Aktionen: Papierkorb und Wisch-Bewertung.
enum UndoAction {
    /// Bewertung vor dem Wischen; `reselect` = danach wurde zum nächsten Track gewechselt.
    case rating(track: Track, oldRating: Int, reselect: Bool)
    /// Datei liegt jetzt im Papierkorb; Info und Listenposition zum Wiederherstellen.
    case trash(track: Track, trashURL: URL, info: TrackInfo, index: Int, wasCurrent: Bool)
    /// Track wurde in einen anderen Ordner verschoben.
    case move(track: Track, fromFolder: String, toFolder: String)
    /// Mehrere Tracks auf einmal verschoben (z. B. alle mit Herz).
    case moveMany(items: [(track: Track, fromFolder: String)], toFolder: String)

    var message: String {
        switch self {
        case .rating: tr("Behalten, weiter zum nächsten Track", "Kept, on to the next track")
        case .trash: tr("In den Papierkorb verschoben", "Moved to trash")
        case .moveMany(let items, let to):
            to.isEmpty ? tr("\(items.count) Tracks in den Hauptordner verschoben", "\(items.count) tracks moved to the main folder")
                       : tr("\(items.count) Tracks verschoben nach „\(to)“", "\(items.count) tracks moved to “\(to)”")
        case .move(_, _, let to):
            to.isEmpty ? tr("In den Hauptordner verschoben", "Moved to the main folder")
                       : tr("Verschoben nach „\(to)“", "Moved to “\(to)”")
        }
    }
}

extension AppModel {

    var canUndo: Bool { !undoStack.isEmpty }

    func registerUndo(_ action: UndoAction) {
        undoStack.append(action)
        if undoStack.count > 20 { undoStack.removeFirst() }
        undoToast = action.message
        undoToastTask?.cancel()
        undoToastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.undoToast = nil
        }
    }

    func hideUndoToast() {
        undoToastTask?.cancel()
        undoToast = nil
    }

    /// Macht die letzte Aktion rückgängig.
    func undo() {
        hideUndoToast()
        guard let action = undoStack.popLast() else { return }
        switch action {
        case .rating(let track, let oldRating, let reselect):
            store.update(track.id) { $0.rating = oldRating }
            if reselect, tracks.contains(where: { $0.id == track.id }) { select(track) }

        case .moveMany(let items, _):
            for item in items {
                if let current = tracks.first(where: { $0.id == item.track.id }) {
                    moveTrack(current, toFolder: item.fromFolder, registerForUndo: false)
                }
            }

        case .move(let track, let from, _):
            if let current = tracks.first(where: { $0.id == track.id }) {
                moveTrack(current, toFolder: from, registerForUndo: false)
            }

        case .trash(let track, let trashURL, let info, let index, let wasCurrent):
            do {
                let restoredURL = try ICloudFiles.restore(trashURL, to: track.url)
                // Falls der alte Name inzwischen belegt war, bekommt die Datei einen neuen Namen
                let directory = (track.id as NSString).deletingLastPathComponent
                let newID = directory.isEmpty ? restoredURL.lastPathComponent : directory + "/" + restoredURL.lastPathComponent
                let restored = Track(
                    id: restoredURL == track.url ? track.id : newID,
                    url: restoredURL,
                    fileName: restoredURL.deletingPathExtension().lastPathComponent,
                    isDownloaded: true,
                    fileSize: track.fileSize
                )
                tracks.insert(restored, at: min(index, tracks.count))
                store.restore(restored.id, info)
                if wasCurrent { select(restored) }
            } catch {
                errorMessage = tr("Wiederherstellen fehlgeschlagen: \(error.localizedDescription)",
                                  "Restoring failed: \(error.localizedDescription)")
            }
        }
    }

    /// Wisch-Modus nach rechts: behalten (Herz bzw. 5 Sterne) und weiter zum nächsten Track.
    func keepAndNext() {
        guard let current = currentTrack else { return }
        let following = track(after: current)
        let old = store.info(current.id).rating
        store.update(current.id) { $0.rating = 5 }
        registerUndo(.rating(track: current, oldRating: old, reselect: following != nil))
        if let following { select(following) }
    }
}
