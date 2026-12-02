import AVFoundation
import MediaPlayer
import ImageIO
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Zwischengespeichertes Artwork-Objekt, damit das Cover beim Aktualisieren nicht flackert.
@MainActor private var artworkCache: (data: Data, artwork: MPMediaItemArtwork)?

/// Sperrbildschirm, Kontrollzentrum, Kopfhörer- und AirPods-Tasten.
///
/// Kopfhörer-Tasten (vom System zugeordnet):
/// 1× drücken = Play/Pause, 2× = nächster Track, 3× = vorheriger Track.
extension AppModel {

    func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { () -> MPRemoteCommandHandlerStatus in
                guard let self else { return .commandFailed }
                if !self.engine.isPlaying { self.togglePlay() }
                return .success
            }
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { () -> MPRemoteCommandHandlerStatus in
                guard let self else { return .commandFailed }
                self.engine.pause()
                return .success
            }
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { () -> MPRemoteCommandHandlerStatus in
                guard let self else { return .commandFailed }
                self.togglePlay()
                return .success
            }
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { () -> MPRemoteCommandHandlerStatus in
                guard let self else { return .commandFailed }
                self.next()
                return .success
            }
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { () -> MPRemoteCommandHandlerStatus in
                guard let self else { return .commandFailed }
                self.previous()
                return .success
            }
        }
        // Zeitleiste auf dem Sperrbildschirm ziehen
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            MainActor.assumeIsolated { () -> MPRemoteCommandHandlerStatus in
                guard let self, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                self.engine.seek(to: event.positionTime)
                return .success
            }
        }

        // Statt ±15-Sekunden-Tasten die Vor/Zurück-Tasten anzeigen
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
    }

    /// Aktualisiert Titel, Interpret, Laufzeit und Position auf dem Sperrbildschirm.
    func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let track = currentTrack else {
            center.nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title(for: track),
            MPMediaItemPropertyPlaybackDuration: engine.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: engine.currentTime,
            // Mit Tempo-Änderung läuft die Zeitleiste entsprechend schneller oder langsamer
            MPNowPlayingInfoPropertyPlaybackRate: engine.isPlaying ? 1 + engine.pitchPercent / 100 : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artist = artist(for: track) {
            info[MPMediaItemPropertyArtist] = artist
        }
        // Dritte Zeile: BPM und Tonart, praktisch beim Sichten mit gesperrtem iPhone
        var details: [String] = []
        if let bpm = currentInfo?.bpm {
            details.append(String(format: "%.1f BPM", bpm * (1 + engine.pitchPercent / 100)))
        }
        if let key = currentInfo?.camelot { details.append(key) }
        info[MPMediaItemPropertyAlbumTitle] = details.isEmpty ? "Paradise Player" : details.joined(separator: " · ")

        if let artwork = currentArtwork() {
            info[MPMediaItemPropertyArtwork] = artwork
        }

        center.nowPlayingInfo = info
        #if os(macOS)
        // Auf dem Mac steuert das die Medientasten und das Kontrollzentrum
        center.playbackState = engine.isPlaying ? .playing : .paused
        #endif
    }

    // MARK: Cover

    /// Lädt das Cover des Tracks im Hintergrund und aktualisiert danach den Sperrbildschirm.
    func loadArtwork(id: String, url: URL) {
        Task { [weak self] in
            let data = await Task.detached(priority: .utility) {
                await AppModel.artworkThumbnail(url: url)
            }.value
            guard let self, self.currentID == id else { return }
            self.artworkData = data
            self.updateNowPlaying()
        }
    }

    private func currentArtwork() -> MPMediaItemArtwork? {
        guard let data = artworkData else { return nil }
        if let cached = artworkCache, cached.data == data { return cached.artwork }
        guard let image = PlatformImage(data: data) else { return nil }
        let artwork = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in
            PlatformImage(data: data) ?? PlatformImage()
        }
        artworkCache = (data, artwork)
        return artwork
    }

    /// Liest das eingebettete Cover (ID3 „APIC“, iTunes „covr“) und verkleinert es auf max. 600 px.
    nonisolated static func artworkThumbnail(url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        var items = (try? await asset.load(.metadata)) ?? []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                if let more = try? await asset.loadMetadata(for: format) { items.append(contentsOf: more) }
            }
        }
        for item in items {
            let id = item.identifier?.rawValue.lowercased() ?? ""
            let isArtwork = item.commonKey == .commonKeyArtwork || id.contains("apic") || id.contains("covr")
            guard isArtwork, let data = (try? await item.load(.dataValue)) ?? nil,
                  let thumbnail = jpegThumbnail(data, maxSide: 600) else { continue }
            return thumbnail
        }
        return nil
    }

    /// Verkleinert ein Bild auf max. `maxSide` Pixel und gibt JPEG zurück (iPhone und Mac).
    nonisolated static func jpegThumbnail(_ data: Data, maxSide: CGFloat) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
