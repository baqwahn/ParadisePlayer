import Foundation

/// Tracks aus iCloud aufs Gerät laden bzw. den Download wieder freigeben („auslagern“).
/// Die Datei bleibt dabei immer in iCloud erhalten, es geht nur um den Platz auf dem Gerät.
extension AppModel {

    /// Anzahl Tracks, die nur in iCloud liegen.
    var cloudOnlyCount: Int { tracks.filter { !$0.isDownloaded }.count }

    /// Stößt den Download an (über iCloud Drive des Systems) und verfolgt den Fortschritt.
    func downloadTracks(_ list: [Track]) {
        let pending = list.filter { !$0.isDownloaded }
        guard !pending.isEmpty else { return }
        for track in pending {
            try? FileManager.default.startDownloadingUbiquitousItem(at: track.url)
        }
        downloadIDs.formUnion(pending.map(\.id))
        downloadTotal = max(downloadTotal, downloadIDs.count)
        watchDownloads()
    }

    /// Prüft alle paar Sekunden, welche Downloads fertig sind, und aktualisiert die Liste.
    private func watchDownloads() {
        guard downloadWatchTask == nil else { return }
        downloadWatchTask = Task { [weak self] in
            while let self, !Task.isCancelled, !self.downloadIDs.isEmpty {
                try? await Task.sleep(for: .seconds(3))
                let pending = self.tracks.filter { self.downloadIDs.contains($0.id) }
                let urls = pending.map { (id: $0.id, url: $0.url) }
                let done: [String] = await Task.detached(priority: .utility) {
                    urls.filter { ICloudFiles.isLocallyAvailable($0.url) }.map(\.id)
                }.value
                // Verschwundene Tracks (gelöscht, verschoben) nicht weiter verfolgen
                let gone = self.downloadIDs.subtracting(self.tracks.map(\.id))
                self.downloadIDs.subtract(gone)
                guard !done.isEmpty else { continue }
                for id in done {
                    if let i = self.tracks.firstIndex(where: { $0.id == id }) { self.tracks[i].isDownloaded = true }
                    self.downloadIDs.remove(id)
                }
                // Neu geladene Tracks gleich analysieren (Qualität, Tags, BPM, Wellenform, LUFS)
                self.readMissingQuality()
                if self.preloadTask == nil || self.preloadProgress == nil { self.startPreload() }
            }
            self?.downloadTotal = 0
            self?.downloadWatchTask = nil
        }
    }

    func stopDownloads() {
        downloadWatchTask?.cancel()
        downloadWatchTask = nil
        downloadIDs = []
        downloadTotal = 0
    }

    /// Gibt den Download frei: Die Datei bleibt in iCloud, belegt aber keinen Platz mehr auf dem Gerät.
    /// Der laufende Track wird nie ausgelagert.
    func evictTracks(_ list: [Track]) {
        let targets = list.filter { $0.isDownloaded && $0.id != currentID }
        guard !targets.isEmpty else { return }
        let urls = targets.map { (id: $0.id, url: $0.url) }
        Task {
            let evicted: [String] = await Task.detached(priority: .utility) {
                urls.compactMap { item in
                    (try? FileManager.default.evictUbiquitousItem(at: item.url)) != nil ? item.id : nil
                }
            }.value
            for id in evicted {
                if let i = tracks.firstIndex(where: { $0.id == id }) { tracks[i].isDownloaded = false }
            }
            if evicted.isEmpty, !targets.isEmpty {
                errorMessage = tr("Diese Tracks liegen nicht in iCloud und können nicht ausgelagert werden.",
                                  "These tracks are not stored in iCloud and cannot be removed from the device.")
            }
        }
    }

    /// Einstellung „Nach dem Bewerten auslagern“: beim Wechsel zum nächsten Track den vorigen freigeben,
    /// wenn er bewertet ist.
    func evictIfRated(_ track: Track?) {
        guard settings.evictAfterRating, let track, store.info(track.id).rating > 0 else { return }
        evictTracks([track])
    }
}
