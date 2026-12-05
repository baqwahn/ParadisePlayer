import SwiftUI

/// Tastaturkürzel fürs Sichten (Mac und iPad mit Tastatur).
///
/// Die Tasten wirken nur im Hauptfenster. Ist ein Textfeld aktiv (Notiz, Titel …),
/// gehen die Tasten ganz normal ins Textfeld.
struct PlayerKeyCommands: ViewModifier {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    /// Für die Hilfe in den Einstellungen: (Taste, Beschreibung)
    static var help: [(String, String)] {
        [
            (tr("Leertaste", "Space"), tr("Abspielen / Pause", "Play / pause")),
            ("→  ←", tr("Vor / zurück springen (Beats)", "Jump forward / back (beats)")),
            ("⌥→  ⌥←", tr("Zum nächsten / vorherigen Abschnitt", "Next / previous section")),
            ("↓  ↑", tr("Nächster / vorheriger Track", "Next / previous track")),
            ("↩", tr("Behalten (Herz bzw. 5 Sterne) und weiter", "Keep (heart or 5 stars) and next")),
            ("⌫", tr("In den Papierkorb", "Move to trash")),
            ("H", tr("Herz an / aus", "Heart on / off")),
            ("1 – 5,  0", tr("Sterne vergeben, 0 entfernt", "Set stars, 0 removes")),
            ("K", "Key Lock"),
            ("V", tr("Vorhören an / aus", "Preview on / off")),
            ("E", tr("Track bearbeiten (Notiz, Tags)", "Edit track (note, tags)")),
            ("+  −", tr("Wellenform hinein- / herauszoomen", "Zoom waveform in / out")),
            ("⌘F", tr("Suchen in der Trackliste", "Search the track list")),
            ("⌘Z", tr("Rückgängig", "Undo")),
        ]
    }

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onKeyPress(phases: [.down, .repeat]) { press in handle(press) }
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        let isArrow = [KeyEquivalent.leftArrow, .rightArrow, .upArrow, .downArrow].contains(press.key)
        // Gedrückt halten wiederholt nur die Pfeiltasten
        if press.phase == .repeat && !isArrow { return .ignored }
        let option = press.modifiers.contains(.option)
        let plain = press.modifiers.isDisjoint(with: [.command, .control])
        guard plain else { return .ignored }

        switch press.key {
        case .space:
            model.togglePlay()
            return .handled
        case .rightArrow:
            if option { model.jumpToSection(forward: true) } else { model.jump(forward: true) }
            return .handled
        case .leftArrow:
            if option { model.jumpToSection(forward: false) } else { model.jump(forward: false) }
            return .handled
        case .downArrow:
            model.next()
            return .handled
        case .upArrow:
            model.previous()
            return .handled
        case .return:
            model.keepAndNext()
            return .handled
        case .delete, .deleteForward:
            model.trashCurrent()
            return .handled
        default:
            break
        }

        guard let current = model.currentTrack else { return .ignored }
        switch press.characters.lowercased() {
        case "h":
            if model.settings.ratingStyle == .heart { model.toggleHeart() } else { model.rate(5) }
        case "1", "2", "3", "4", "5":
            let stars = Int(press.characters) ?? 0
            model.setRating(stars, for: current)
        case "0":
            model.setRating(0, for: current)
        case "k":
            model.engine.keyLock.toggle()
        case "v":
            model.previewMode.toggle()
        case "e":
            model.editRequest = current
        case "+", "=":
            withAnimation(.easeOut(duration: 0.2)) { model.waveformZoom = AppModel.zoomStep(model.waveformZoom, in: true) }
        case "-":
            withAnimation(.easeOut(duration: 0.2)) { model.waveformZoom = AppModel.zoomStep(model.waveformZoom, in: false) }
        default:
            return .ignored
        }
        return .handled
    }
}

extension View {
    func playerKeyCommands() -> some View { modifier(PlayerKeyCommands()) }
}
