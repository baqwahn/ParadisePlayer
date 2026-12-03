import Foundation

/// Vorladen im Hintergrund: Nach dem Einlesen des Ordners liest die App für alle schon
/// heruntergeladenen Tracks die Tags (Titel, Interpret, BPM, Tonart) und misst bei Bedarf
/// das Tempo von Tracks ohne BPM-Tag. So sind Sortierung und Filter sofort vollständig.
///
/// Immer nur ein Track zur Zeit und mit niedriger Priorität, damit die Wiedergabe ungestört bleibt.
extension AppModel {

    func startPreload() {
        preloadTask?.cancel()
        preloadProgress = nil
        let analyzeBPM = settings.preloadBPM
        let candidates = tracks.filter(\.isDownloaded)
        let needTags = candidates.filter { store.info($0.id).tagsVersion < MetadataReader.version }
        let analyzeAudio = settings.preloadAnalysis
        guard !needTags.isEmpty || (analyzeBPM && candidates.contains { store.info($0.id).bpm == nil }) || analyzeAudio else { return }

        preloadTask = Task { [weak self] in
            guard let self else { return }

            // 1. Tags lesen (schnell, nur der Dateikopf)
            self.preloadProgress = (0, needTags.count, tr("Tags", "Tags"))
            for (i, track) in needTags.enumerated() {
                if Task.isCancelled { return }
                let url = track.url
                let tags = await Task.detached(priority: .background) { await MetadataReader.read(url: url) }.value
                if Task.isCancelled { return }
                self.applyTags(tags, to: track.id)
                self.preloadProgress = (i + 1, needTags.count, tr("Tags", "Tags"))
            }

            // 2. Tempo messen für Tracks ohne BPM-Tag (dekodiert die Datei, dauert je Track ein paar Sekunden)
            if analyzeBPM {
                let needBPM = self.tracks.filter { $0.isDownloaded && self.store.info($0.id).bpm == nil }
                let minBPM = self.settings.minBPM
                for (i, track) in needBPM.enumerated() {
                    if Task.isCancelled { return }
                    self.preloadProgress = (i, needBPM.count, "BPM")
                    // Läuft der Track gerade, übernimmt das die normale Analyse
                    if track.id == self.currentID { continue }
                    let url = track.url
                    let bpm: Double? = await Task.detached(priority: .background) {
                        try? BPMDetector.detect(url: url, minBPM: minBPM)
                    }.value
                    if Task.isCancelled { return }
                    if let bpm, self.store.info(track.id).bpm == nil {
                        self.store.update(track.id) { $0.bpm = bpm; $0.bpmFromTag = false }
                    }
                }
            }
            // 3. Wellenform und LUFS in einem Durchgang, dazu die Fake-320-Prüfung
            if analyzeAudio {
                let needAnalysis = self.tracks.filter { track in
                    guard track.isDownloaded else { return false }
                    let info = self.store.info(track.id)
                    let key = WaveformGenerator.cacheKey(id: track.id, size: track.fileSize)
                    return info.lufs == nil
                        || info.spectrumVersion < SpectrumAnalyzer.version
                        || !WaveformGenerator.isCached(key: key)
                }
                for (i, track) in needAnalysis.enumerated() {
                    if Task.isCancelled { return }
                    self.preloadProgress = (i, needAnalysis.count, tr("Analyse", "Analysis"))
                    // Der laufende Track wird von der normalen Analyse erledigt
                    if track.id == self.currentID { continue }
                    let url = track.url
                    let key = WaveformGenerator.cacheKey(id: track.id, size: track.fileSize)
                    let needSpectrum = self.store.info(track.id).spectrumVersion < SpectrumAnalyzer.version
                    let (loudness, spectrum) = await Task.detached(priority: .background) {
                        let loudness = try? TrackAnalyzer.preanalyze(url: url, cacheKey: key)
                        let spectrum = needSpectrum ? (try? SpectrumAnalyzer.analyze(url: url)) : nil
                        return (loudness, spectrum)
                    }.value
                    if Task.isCancelled { return }
                    self.store.update(track.id) { info in
                        if let loudness {
                            info.lufs = loudness.integratedLUFS
                            info.truePeak = loudness.truePeakDB
                        }
                        if needSpectrum {
                            info.spectrum = spectrum
                            info.spectrumVersion = SpectrumAnalyzer.version
                        }
                    }
                }
            }
            self.preloadProgress = nil
        }
    }

    func stopPreload() {
        preloadTask?.cancel()
        preloadTask = nil
        preloadProgress = nil
    }

    /// Übernimmt gelesene Tags; von Hand korrigierte Felder bleiben unangetastet.
    func applyTags(_ tags: MetadataReader.Tags, to id: String) {
        store.update(id) { info in
            if let title = tags.title, !info.titleEdited { info.title = title }
            if let artist = tags.artist, !info.artistEdited { info.artist = artist }
            if let bpm = tags.bpm, !info.bpmEdited { info.bpm = bpm; info.bpmFromTag = true }
            if let key = tags.camelot, !info.keyEdited { info.camelot = key }
            info.tagsVersion = MetadataReader.version
        }
    }
}
