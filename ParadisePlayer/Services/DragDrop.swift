import SwiftUI
import UniformTypeIdentifiers

// MARK: - Dateien hineinkopieren

extension ICloudFiles {

    /// Kopiert eine Audiodatei in einen Ordner des Musikordners ("" = Hauptordner).
    /// Liegt dort schon eine Datei gleichen Namens, bekommt die neue einen Zusatz.
    nonisolated static func importFile(_ source: URL, toFolder folder: String, root: URL) throws -> URL {
        var dir = root
        if !folder.isEmpty { dir = dir.appendingPathComponent(folder, isDirectory: true) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var destination = dir.appendingPathComponent(source.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            destination = uniqueURL(for: source.lastPathComponent, in: dir)
        }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }

        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: source, options: [],
            writingItemAt: destination, options: .forReplacing,
            error: &coordError
        ) { src, dst in
            do { try FileManager.default.copyItem(at: src, to: dst) } catch { copyError = error }
        }
        if let coordError { throw coordError }
        if let copyError { throw copyError }
        return destination
    }
}

extension AppModel {

    /// Abgelegte Dateien/Ordner verarbeiten:
    /// - genau ein Ordner, keine Audiodateien: wird als Musikordner geöffnet
    /// - Audiodateien: werden in den Musikordner kopiert (in den Ordner des Ordner-Filters, falls gewählt)
    func handleDrop(_ urls: [URL]) {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        let audio = urls.filter { ICloudFiles.audioExtensions.contains($0.pathExtension.lowercased()) }

        if audio.isEmpty, folders.count == 1, let folderURL = folders.first {
            chooseFolder(folderURL)
            return
        }
        guard !audio.isEmpty else {
            errorMessage = tr("Hier lassen sich Audiodateien oder ein Musikordner ablegen.",
                              "You can drop audio files or a music folder here.")
            return
        }
        guard let root = folder.rootURL else {
            errorMessage = tr("Bitte zuerst einen Musikordner wählen.", "Please choose a music folder first.")
            return
        }
        let target = folderFilter ?? ""
        Task {
            let failed: Int = await Task.detached(priority: .userInitiated) {
                var failed = 0
                for url in audio {
                    if (try? ICloudFiles.importFile(url, toFolder: target, root: root)) == nil { failed += 1 }
                }
                return failed
            }.value
            await reload()
            if failed > 0 {
                errorMessage = tr("\(failed) von \(audio.count) Dateien konnten nicht kopiert werden.",
                                  "\(failed) of \(audio.count) files could not be copied.")
            }
        }
    }
}

// MARK: - Tracks herausziehen

extension View {
    /// Track als echte Datei herausziehen (Finder, Rekordbox, DAW, Browser-Upload).
    /// Nur auf Mac und iPad; auf dem iPhone bleibt langes Drücken für das Menü.
    @ViewBuilder
    func trackDrag(_ track: Track, title: String) -> some View {
        if Platform.showsHoverControls && track.isDownloaded {
            // Übergibt die Datei selbst (file-URL), wie beim Ziehen aus dem Finder
            draggable(track.url) {
                Label(title, systemImage: "music.note")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(Theme.surfaceRaised))
            }
        } else {
            self
        }
    }
}
