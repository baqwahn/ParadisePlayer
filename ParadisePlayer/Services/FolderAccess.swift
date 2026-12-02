import Foundation
import Observation

/// Merkt sich den gewählten Musikordner dauerhaft (Security-Scoped Bookmark),
/// damit die App nach dem Neustart ohne erneute Auswahl darauf zugreifen kann.
/// Für Ordner in iCloud Drive ist keine eigene iCloud-Berechtigung nötig:
/// Die Freigabe erfolgt über die Ordnerauswahl des Systems.
@MainActor
@Observable
final class FolderAccess {
    private(set) var rootURL: URL?

    @ObservationIgnored private var isAccessing = false
    private let defaultsKey = "rootFolderBookmark"

    /// Auf dem Mac (App Sandbox) braucht der dauerhafte Zugriff ein Bookmark mit Sicherheitsbereich.
    #if os(macOS)
    private let createOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
    private let createOptions: URL.BookmarkCreationOptions = [.minimalBookmark]
    private let resolveOptions: URL.BookmarkResolutionOptions = []
    #endif

    init() {
        restore()
    }

    func select(_ url: URL) throws {
        stopAccessing()
        // Am Mac liefert die Ordnerauswahl oft schon freigegebene URLs; dann meldet
        // startAccessing… "false", obwohl der Zugriff klappt. Nur abbrechen, wenn der Ordner
        // wirklich nicht lesbar ist.
        let accessing = url.startAccessingSecurityScopedResource()
        isAccessing = accessing
        guard accessing || FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) else {
            throw FileAccessError.accessDenied
        }
        let data = try url.bookmarkData(options: createOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: defaultsKey)
        rootURL = url
    }

    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: resolveOptions, relativeTo: nil, bookmarkDataIsStale: &isStale) else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        guard accessing || FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) else { return }
        isAccessing = accessing
        if isStale, let fresh = try? url.bookmarkData(options: createOptions, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: defaultsKey)
        }
        rootURL = url
    }

    private func stopAccessing() {
        if isAccessing, let rootURL { rootURL.stopAccessingSecurityScopedResource() }
        isAccessing = false
    }
}
