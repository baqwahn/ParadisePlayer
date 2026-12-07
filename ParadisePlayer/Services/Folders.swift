import Foundation

// MARK: - Dateisystem

extension ICloudFiles {

    /// Alle Unterordner des Musikordners als relative Pfade (z. B. "Warm-up", "Techno/Peak"),
    /// ohne Papierkorb, Auswahl und versteckte Ordner.
    nonisolated static func subfolders(root: URL) -> [String] {
        var result: [String] = []
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: root, options: [], error: &coordError) { dir in
            guard let enumerator = FileManager.default.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants, .skipsHiddenFiles],
                errorHandler: { _, _ in true }
            ) else { return }
            for case let url as URL in enumerator {
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                if reservedFolderNames.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                // Ordnerpfade ohne Schrägstrich am Ende ("News/" -> "News")
                var path = relativePath(of: url, root: dir)
                while path.hasSuffix("/") { path.removeLast() }
                result.append(path)
            }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Legt einen Unterordner im Musikordner an und gibt seinen relativen Pfad zurück.
    nonisolated static func createFolder(named name: String, in parent: String = "", root: URL) throws -> String {
        let clean = safeFolderName(name)
        var dir = root
        if !parent.isEmpty { dir = dir.appendingPathComponent(parent, isDirectory: true) }
        let url = dir.appendingPathComponent(clean, isDirectory: true)
        var coordError: NSError?
        var createError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordError) { target in
            do { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) }
            catch { createError = error }
        }
        if let coordError { throw coordError }
        if let createError { throw createError }
        return parent.isEmpty ? clean : parent + "/" + clean
    }

    /// Verschiebt eine Datei in einen Unterordner ("" = Hauptordner). Bei belegtem Namen mit Zusatz.
    nonisolated static func move(_ url: URL, toFolder folder: String, root: URL) throws -> URL {
        var dir = root
        if !folder.isEmpty { dir = dir.appendingPathComponent(folder, isDirectory: true) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var destination = dir.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            destination = uniqueURL(for: url.lastPathComponent, in: dir)
        }
        var coordError: NSError?
        var moveError: Error?
        NSFileCoordinator().coordinate(
            writingItemAt: url, options: .forMoving,
            writingItemAt: destination, options: .forReplacing,
            error: &coordError
        ) { src, dst in
            do { try FileManager.default.moveItem(at: src, to: dst) } catch { moveError = error }
        }
        if let coordError { throw coordError }
        if let moveError { throw moveError }
        return destination
    }
}

// MARK: - App

extension AppModel {

    /// Ordner eines Tracks relativ zum Musikordner ("" = Hauptordner).
    func folderPath(of track: Track) -> String {
        (track.id as NSString).deletingLastPathComponent
    }

    /// Anzeigename eines Ordners: letzter Teil, "Hauptordner" für "".
    func folderLabel(_ folder: String) -> String {
        folder.isEmpty ? tr("Hauptordner", "Main folder") : folder
    }

    /// Liest die Unterordner neu ein (nach dem Scannen und nach dem Anlegen).
    func refreshSubfolders() async {
        guard let root = folder.rootURL else { subfolders = []; return }
        subfolders = await Task.detached(priority: .utility) { ICloudFiles.subfolders(root: root) }.value
        if let filter = folderFilter, !filter.isEmpty, !subfolders.contains(filter) { folderFilter = nil }
    }

    /// Verschiebt einen Track in einen Ordner. Bewertung, Notiz und Kategorien wandern mit.
    @discardableResult
    func moveTrack(_ track: Track, toFolder rawTarget: String, registerForUndo: Bool = true) -> Track? {
        guard let root = folder.rootURL else { return nil }
        var target = rawTarget
        while target.hasSuffix("/") { target.removeLast() }
        let source = folderPath(of: track)
        guard source != target else { return nil }
        do {
            let newURL = try ICloudFiles.move(track.url, toFolder: target, root: root)
            let name = newURL.lastPathComponent
            let moved = Track(
                id: target.isEmpty ? name : target + "/" + name,
                url: newURL,
                fileName: newURL.deletingPathExtension().lastPathComponent,
                isDownloaded: track.isDownloaded,
                fileSize: track.fileSize
            )
            let info = store.info(track.id)
            store.remove(track.id)
            store.restore(moved.id, info)
            if let i = tracks.firstIndex(where: { $0.id == track.id }) { tracks[i] = moved }
            if lastPlayedID == track.id { lastPlayedID = moved.id }
            if currentID == track.id { currentID = moved.id }
            if playedIDs.remove(track.id) != nil { playedIDs.insert(moved.id) }
            if registerForUndo {
                registerUndo(.move(track: moved, fromFolder: source, toFolder: target))
            }
            return moved
        } catch {
            errorMessage = tr("Verschieben fehlgeschlagen: \(error.localizedDescription)",
                              "Moving failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// „Neuer Ordner …“ aus dem Track-Menü: Ordner anlegen und Track hineinschieben.
    /// Verschiebt mehrere Tracks auf einmal (z. B. alle mit Herz). Ein Rückgängig für alle.
    func moveTracks(_ list: [Track], toFolder rawTarget: String) {
        var target = rawTarget
        while target.hasSuffix("/") { target.removeLast() }
        var moved: [(track: Track, fromFolder: String)] = []
        for track in list {
            let from = folderPath(of: track)
            guard from != target else { continue }
            if let now = moveTrack(track, toFolder: target, registerForUndo: false) {
                moved.append((now, from))
            }
        }
        guard !moved.isEmpty else { return }
        if moved.count == 1 {
            registerUndo(.move(track: moved[0].track, fromFolder: moved[0].fromFolder, toFolder: target))
        } else {
            registerUndo(.moveMany(items: moved, toFolder: target))
        }
    }

    /// Kopiert Tracks in einen Ordner. Die Originale bleiben, die Kopien bekommen
    /// Bewertung, Notiz, Kategorien und Korrekturen mit.
    func copyTracks(_ list: [Track], toFolder rawTarget: String) {
        guard let root = folder.rootURL else { return }
        var target = rawTarget
        while target.hasSuffix("/") { target.removeLast() }
        let items = list.filter { folderPath(of: $0) != target }.map { (id: $0.id, url: $0.url, info: store.info($0.id)) }
        guard !items.isEmpty else { return }
        Task {
            let results: [(newID: String, info: TrackInfo)?] = await Task.detached(priority: .userInitiated) {
                items.map { item -> (newID: String, info: TrackInfo)? in
                    guard let copied = try? ICloudFiles.importFile(item.url, toFolder: target, root: root) else { return nil }
                    let name = copied.lastPathComponent
                    return (target.isEmpty ? name : target + "/" + name, item.info)
                }
            }.value
            for result in results.compactMap({ $0 }) { store.restore(result.newID, result.info) }
            let failed = results.filter { $0 == nil }.count
            await reload()
            if failed > 0 {
                errorMessage = tr("\(failed) von \(items.count) Tracks konnten nicht kopiert werden.",
                                  "\(failed) of \(items.count) tracks could not be copied.")
            }
        }
    }

    func createFolderAndMove(named name: String, tracks list: [Track]) {
        guard let root = folder.rootURL, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            let created = try ICloudFiles.createFolder(named: name, root: root)
            if !subfolders.contains(created) {
                subfolders.append(created)
                subfolders.sort { $0.localizedStandardCompare($1) == .orderedAscending }
            }
            if !list.isEmpty {
                if newFolderCopies { copyTracks(list, toFolder: created) } else { moveTracks(list, toFolder: created) }
            }
            newFolderCopies = false
        } catch {
            errorMessage = tr("Ordner konnte nicht angelegt werden: \(error.localizedDescription)",
                              "The folder could not be created: \(error.localizedDescription)")
        }
    }
}
