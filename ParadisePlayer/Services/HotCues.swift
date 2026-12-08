import SwiftUI

/// Von Hand gesetzter Cue-Punkt auf einem der 8 Pads (A–H).
nonisolated struct HotCue: Codable, Sendable, Hashable {
    var slot: Int
    var time: Double
}

/// Marker für die Wellenform.
struct HotCueMarker: Hashable {
    var label: String
    var time: Double
    var color: Color
    var isAuto: Bool
}

/// Zustand eines Pads im Player.
struct HotCuePad: Identifiable {
    var slot: Int
    var time: Double?
    var isAuto: Bool
    var id: Int { slot }
}

enum HotCueStyle {
    static let letters = ["A", "B", "C", "D", "E", "F", "G", "H"]
    /// Farben wie bei DJ-Programmen üblich: Rot, Orange, Gelb, Grün, Türkis, Blau, Violett, Pink.
    static let colors: [Color] = [
        Color(hex: 0xE8363A), Color(hex: 0xFF8A1F), Color(hex: 0xF5D33B), Color(hex: 0x3DD68C),
        Color(hex: 0x2EC4D6), Color(hex: 0x3B82F6), Color(hex: 0x9B5CF6), Color(hex: 0xF0287A),
    ]
}

extension AppModel {

    /// Automatischer Vorschlag aus der Abschnittserkennung: A = erster Beat, B = erster Break,
    /// C = erster Drop, D = Outro. E–H bleiben für eigene Punkte.
    private func autoCueTime(slot: Int, info: TrackInfo) -> Double? {
        guard settings.autoHotCues, !info.hiddenAutoCues.contains(slot) else { return nil }
        switch slot {
        case 0: return cuePoints.first { $0.kind == .beatIn }?.time
        case 1: return cuePoints.first { $0.kind == .breakdown }?.time
        case 2: return cuePoints.first { $0.kind == .drop }?.time
        case 3: return cuePoints.last { $0.kind == .outro }?.time
        default: return nil
        }
    }

    /// Die 8 Pads des laufenden Tracks: eigene Cues, sonst (falls eingeschaltet) automatische Vorschläge.
    var hotCuePads: [HotCuePad] {
        guard let id = currentID else { return [] }
        let info = store.info(id)
        return (0..<8).map { slot in
            if let cue = info.hotCues.first(where: { $0.slot == slot }) {
                return HotCuePad(slot: slot, time: cue.time, isAuto: false)
            }
            return HotCuePad(slot: slot, time: autoCueTime(slot: slot, info: info), isAuto: true)
        }
    }

    /// Marker für die Wellenform.
    var hotCueMarkers: [HotCueMarker] {
        hotCuePads.compactMap { pad in
            pad.time.map { HotCueMarker(label: HotCueStyle.letters[pad.slot], time: $0,
                                        color: HotCueStyle.colors[pad.slot], isAuto: pad.isAuto) }
        }
    }

    /// Pad angetippt: belegt -> dorthin springen, leer -> Cue an der aktuellen Stelle setzen.
    func tapHotCue(_ slot: Int) {
        guard currentID != nil else { return }
        if let time = hotCuePads.first(where: { $0.slot == slot })?.time {
            userSeek(to: time)
        } else {
            setHotCue(slot, at: engine.currentTime)
        }
    }

    /// Setzt einen Cue, eingerastet auf den nächsten sinnvollen Punkt.
    func setHotCue(_ slot: Int, at time: Double) {
        guard let id = currentID else { return }
        let snapped = snappedCueTime(time)
        store.update(id) { info in
            info.hotCues.removeAll { $0.slot == slot }
            info.hotCues.append(HotCue(slot: slot, time: snapped))
            info.hotCues.sort { $0.slot < $1.slot }
            info.hiddenAutoCues.removeAll { $0 == slot }
        }
    }

    /// Langes Drücken: eigenen Cue löschen bzw. automatischen Vorschlag für dieses Pad ausblenden.
    func deleteHotCue(_ slot: Int) {
        guard let id = currentID else { return }
        store.update(id) { info in
            if info.hotCues.contains(where: { $0.slot == slot }) {
                info.hotCues.removeAll { $0.slot == slot }
            } else if !info.hiddenAutoCues.contains(slot) {
                info.hiddenAutoCues.append(slot)
            }
        }
    }

    /// Einrasten: erst auf einen erkannten Abschnitt in der Nähe (±1,5 s), sonst auf den nächsten
    /// Taktanfang, im starken Zoom (ab 8×) auf den nächsten Schlag.
    func snappedCueTime(_ time: Double) -> Double {
        guard settings.snapHotCues else { return time }
        if let section = cuePoints.min(by: { abs($0.time - time) < abs($1.time - time) }),
           abs(section.time - time) < 1.5 {
            return section.time
        }
        if let grid = beatGrid {
            let unit = waveformZoom >= 8 ? grid.period : grid.period * 4
            let snapped = grid.origin + ((time - grid.origin) / unit).rounded() * unit
            if snapped >= 0, snapped < engine.duration { return snapped }
        }
        return time
    }
}
