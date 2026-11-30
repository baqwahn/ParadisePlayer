import MediaPlayer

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

        center.nowPlayingInfo = info
    }
}
