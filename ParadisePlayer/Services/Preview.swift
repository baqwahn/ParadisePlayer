import Foundation

/// Automatisches Vorhören: INTRO ▸ BREAK ▸ DROP ▸ nächster Track.
/// Die Etappen werden über die Spielzeit des Tracks gemessen, Pausen halten den Ablauf also an.
extension AppModel {

    /// Aktive Etappen in Reihenfolge (Dauer > 0)
    var enabledPreviewStages: [PreviewStage] {
        PreviewStage.allCases.filter { previewSeconds(for: $0) > 0 }
    }

    func previewSeconds(for stage: PreviewStage) -> Double {
        switch stage {
        case .intro: Double(settings.previewIntro)
        case .breakdown: Double(settings.previewBreak)
        case .drop: Double(settings.previewDrop)
        }
    }

    /// Restzeit der laufenden Etappe in Sekunden
    var previewRemaining: Double {
        max(0, previewStageLength - (engine.currentTime - previewStageStart))
    }

    func previewModeChanged() {
        previewTask?.cancel()
        previewSuspended = false
        previewStage = nil
        guard previewMode else { return }
        if let id = currentID, engine.isLoaded {
            // Laufender Track: ab jetzt mit der ersten Etappe weitermachen
            startPreview(for: id)
        } else if let first = visibleTracks.first {
            select(first)
        }
    }

    /// Startet den Ablauf für den gerade geladenen Track.
    func startPreview(for id: String, from stage: PreviewStage? = nil) {
        previewTask?.cancel()
        previewSuspended = false
        var stages = enabledPreviewStages
        if let stage, let i = stages.firstIndex(of: stage) { stages = Array(stages[i...]) }
        guard previewMode, !stages.isEmpty else {
            previewStage = nil
            return
        }
        // Beim normalen Start spielt das Intro ab der aktuellen Position, ohne Sprung
        let seekFirst = stage != nil || stages.first != .intro
        previewLastTarget = 0
        previewTask = Task { [weak self] in
            await self?.runPreview(id: id, stages: stages, seekFirst: seekFirst)
        }
    }

    /// Etappe in der Leiste angetippt: direkt dorthin springen und von dort weiterlaufen.
    func previewJump(to stage: PreviewStage) {
        guard let id = currentID else { return }
        startPreview(for: id, from: stage)
    }

    /// "Ganz hören": Track normal weiterspielen, beim nächsten Track geht es wieder automatisch weiter.
    func previewListenFully() {
        previewTask?.cancel()
        previewSuspended = true
        previewStage = nil
    }

    /// Manuelles Springen oder Wischen hält die Automatik für diesen Track an.
    func suspendPreviewForManualControl() {
        guard previewMode, previewStage != nil else { return }
        previewListenFully()
    }

    // MARK: Ablauf

    private func runPreview(id: String, stages: [PreviewStage], seekFirst: Bool) async {
        for (index, stage) in stages.enumerated() {
            guard isPreviewActive(for: id) else { return }

            if index > 0 || seekFirst {
                guard let target = await previewTarget(for: stage), isPreviewActive(for: id) else {
                    continue   // Stelle nicht sinnvoll (z. B. zu nah am Ende): Etappe überspringen
                }
                previewLastTarget = target
                engine.seek(to: target)
            }

            previewStage = stage
            previewStageStart = engine.currentTime
            previewStageLength = previewSeconds(for: stage)

            while true {
                try? await Task.sleep(for: .milliseconds(200))
                guard isPreviewActive(for: id) else { return }
                if engine.currentTime - previewStageStart >= previewStageLength { break }
            }
        }
        guard isPreviewActive(for: id) else { return }
        previewStage = nil
        next()
    }

    private func isPreviewActive(for id: String) -> Bool {
        previewMode && !previewSuspended && currentID == id && !Task.isCancelled
    }

    /// Ziel für eine Etappe: Marker, sonst feste Stelle (10 %, 40 %, 70 %).
    private func previewTarget(for stage: PreviewStage) async -> Double? {
        // Auf die Analyse warten, falls die Abschnitte noch nicht berechnet sind (höchstens 4 s)
        var waited = 0.0
        while waveform == nil && waited < 4 {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 0.25
        }
        let duration = engine.duration
        guard duration > 0 else { return nil }
        let now = engine.currentTime

        let target: Double
        switch stage {
        case .intro:
            target = 0
        case .breakdown:
            target = cuePoints.first(where: { $0.kind == .breakdown && $0.time > now })?.time
                ?? cuePoints.first(where: { $0.kind == .breakdown })?.time
                ?? duration * 0.4
        case .drop:
            let after = max(previewLastTarget, now)
            target = cuePoints.first(where: { $0.kind == .drop && $0.time > after })?.time
                ?? cuePoints.first(where: { $0.kind == .drop })?.time
                ?? max(duration * 0.7, after + 5)
        }
        // Nicht in die letzten Sekunden springen
        guard target < duration - 5 else { return nil }
        return target
    }
}
