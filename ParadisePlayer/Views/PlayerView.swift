import SwiftUI

struct PlayerView: View {
    @Environment(AppModel.self) private var model
    @Binding var showEQ: Bool
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    /// iPhone: etwas kompakter, damit die Karte nicht unter die Kopfleiste rutscht
    private var isCompact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }
    @State private var sectionJumpTrigger = false
    @State private var editingTrack: Track?
    /// Wisch-Modus auf dem Titel: aktuelle Verschiebung und ob die Schwelle erreicht ist.
    @State private var swipeOffset: CGFloat = 0
    @State private var swipeArmed = false

    private static let swipeThreshold: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 14 : 18) {
            header
            // Feste Höhe für die LUFS-Zeile: Die Wellenform springt nicht, wenn die Werte nachträglich erscheinen
            ZStack(alignment: .leading) {
                Color.clear.frame(height: 22)
                loudnessRow
                // Mac: Zoom-Knöpfe rechts über der Wellenform (mit Trackpad geht auch Aufziehen)
                if Platform.isMac && model.currentTrack != nil {
                    HStack(spacing: 6) {
                        Spacer()
                        zoomButton("minus", enabled: model.waveformZoom > 1, zoomIn: false)
                        zoomButton("plus", enabled: model.waveformZoom < WaveformScrubber.maxZoom, zoomIn: true)
                    }
                    .padding(.top, -6)
                }
            }

            WaveformScrubber(
                waveform: model.waveform,
                duration: model.engine.duration,
                statusText: statusText,
                isBusy: isBusy,
                currentTime: { model.engine.currentTime },
                onSeek: { model.userSeek(to: $0) },
                loudness: model.loudnessCurve,
                showLoudness: model.settings.showLoudnessCurve,
                target: model.settings.loudnessTarget,
                palette: model.settings.waveformPalette,
                showPeaks: model.settings.showPeakMarks,
                cuePoints: model.settings.showCuePoints ? model.cuePoints : [],
                hotCues: model.settings.showHotCues ? model.hotCueMarkers : [],
                detail: model.detailWaveform,
                beatGrid: model.settings.showBeatGrid ? model.beatGrid : nil,
                height: isCompact ? 165 : 180,
                zoom: Binding(get: { model.waveformZoom }, set: { model.waveformZoom = $0 })
            )

            timeRow
            if model.settings.showHotCues && model.currentTrack != nil {
                hotCueRow
            }
            transport
            pitchRow
            actionRow
            categoryRow
        }
        .card(padding: isCompact ? 16 : 20)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .sheet(item: $editingTrack) { track in
            EditTagsView(track: track)
                .presentationBackground(Theme.background)
                .macSheetSize()
        }
        .onChange(of: model.editRequest) { _, request in
            guard let request else { return }
            editingTrack = request
            model.editRequest = nil
        }
    }

    private var statusText: String? {
        switch model.loadState {
        case .downloading: tr("Lädt aus iCloud …", "Downloading from iCloud …")
        case .loading: model.waveform == nil && model.currentTrack != nil ? tr("Wird geladen …", "Loading …") : nil
        case .ready: model.waveform == nil ? tr("Wellenform wird berechnet …", "Calculating waveform …") : nil
        case .failed: tr("Laden fehlgeschlagen", "Loading failed")
        case .idle: model.currentTrack == nil ? tr("Track aus der Liste wählen", "Choose a track from the list") : nil
        }
    }

    private var isBusy: Bool {
        switch model.loadState {
        case .downloading, .loading: true
        case .ready: model.waveform == nil
        case .failed, .idle: false
        }
    }

    // MARK: Cue-Pads

    /// 8 Pads A–H: Tippen auf leeres Pad setzt einen Cue (eingerastet), auf belegtes springt dorthin.
    /// Lange drücken (bzw. Rechtsklick) löscht. Blasse, gestrichelte Pads sind automatische Vorschläge.
    private var hotCueRow: some View {
        HStack(spacing: 6) {
            ForEach(model.hotCuePads) { pad in
                hotCuePad(pad)
            }
        }
    }

    private func hotCuePad(_ pad: HotCuePad) -> some View {
        let color = HotCueStyle.colors[pad.slot]
        let filled = pad.time != nil
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Text(HotCueStyle.letters[pad.slot])
            .font(.caption.weight(.heavy))
            .foregroundStyle(filled ? (pad.isAuto ? color : Color.black.opacity(0.8)) : Theme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(shape.fill(filled ? (pad.isAuto ? color.opacity(0.15) : color) : Theme.surfaceRaised))
            .overlay(
                shape.strokeBorder(filled ? color.opacity(pad.isAuto ? 0.8 : 0) : Theme.border,
                                   style: StrokeStyle(lineWidth: 1, dash: pad.isAuto && filled ? [3, 2] : []))
            )
            .contentShape(shape)
            .onTapGesture { model.tapHotCue(pad.slot) }
            .onLongPressGesture(minimumDuration: 0.5) {
                Haptics.impact()
                model.deleteHotCue(pad.slot)
            }
            .contextMenu {
                Button {
                    model.setHotCue(pad.slot, at: model.engine.currentTime)
                } label: {
                    Label(tr("Hier setzen", "Set here"), systemImage: "mappin")
                }
                if filled {
                    Button(role: .destructive) { model.deleteHotCue(pad.slot) } label: {
                        Label(tr("Löschen", "Delete"), systemImage: "trash")
                    }
                }
            }
            .accessibilityLabel(tr("Cue \(HotCueStyle.letters[pad.slot])", "Cue \(HotCueStyle.letters[pad.slot])"))
            .accessibilityValue(filled ? (pad.isAuto ? tr("Vorschlag", "Suggestion") : tr("gesetzt", "set")) : tr("leer", "empty"))
            .accessibilityHint(filled ? tr("Springt zum Cue. Lange drücken löscht.", "Jumps to the cue. Long-press to delete.")
                                      : tr("Setzt hier einen Cue.", "Sets a cue here."))
    }

    // MARK: Lautstärke (Mac)

    private var macVolumeSlider: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            Slider(value: Binding(get: { model.settings.volume }, set: { model.settings.volume = $0 }), in: 0...1)
                .tint(Theme.neonPink)
                .frame(width: 120)
                .accessibilityLabel(tr("Lautstärke", "Volume"))
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: Zoom (Mac)

    private func zoomButton(_ symbol: String, enabled: Bool, zoomIn: Bool) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                model.waveformZoom = AppModel.zoomStep(model.waveformZoom, in: zoomIn)
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(enabled ? Theme.text : Theme.textSecondary.opacity(0.5))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.surfaceRaised))
                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(zoomIn ? tr("Hineinzoomen", "Zoom in") : tr("Herauszoomen", "Zoom out"))
    }

    // MARK: Kopf

    /// Kopf mit Wisch-Modus: nach rechts behalten und weiter, nach links in den Papierkorb.
    private var header: some View {
        ZStack {
            if swipeOffset != 0 { swipeHint }
            headerContent
                .offset(x: swipeOffset)
        }
        .gesture(swipeGesture, including: model.settings.swipeOnTitle && model.currentTrack != nil ? .all : .subviews)
        .sensoryFeedback(.impact(weight: .medium), trigger: swipeArmed) { _, armed in armed }
    }

    /// Hinweis, der beim Wischen unter dem Titel sichtbar wird.
    private var swipeHint: some View {
        let keep = swipeOffset > 0
        let progress = min(1, abs(swipeOffset) / Self.swipeThreshold)
        let color = keep ? Theme.neonPink : Theme.danger
        let keepText = model.settings.ratingStyle == .heart ? tr("Herz und weiter", "Heart and next") : tr("5 Sterne und weiter", "5 stars and next")
        return HStack(spacing: 8) {
            if !keep { Spacer() }
            Image(systemName: keep ? "heart.fill" : "trash.fill")
                .font(.system(size: 22, weight: .bold))
            Text(keep ? keepText : tr("Papierkorb", "Trash"))
                .font(.subheadline.weight(.semibold))
            if keep { Spacer() }
        }
        .foregroundStyle(color)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusField, style: .continuous)
                .fill(color.opacity(swipeArmed ? 0.22 : 0.10))
        )
        .opacity(0.3 + 0.7 * progress)
        .scaleEffect(swipeArmed ? 1 : 0.97)
        .animation(.spring(response: 0.25), value: swipeArmed)
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                let dx = value.translation.width
                // Nur waagerechtes Wischen zählt
                guard abs(dx) > abs(value.translation.height) else { return }
                swipeOffset = dx
                swipeArmed = abs(dx) >= Self.swipeThreshold
            }
            .onEnded { value in
                let dx = value.translation.width
                let armed = abs(dx) >= Self.swipeThreshold && abs(dx) > abs(value.translation.height)
                swipeArmed = false
                if armed {
                    withAnimation(.easeIn(duration: 0.15)) { swipeOffset = dx > 0 ? 500 : -500 }
                    Task {
                        try? await Task.sleep(for: .milliseconds(150))
                        if dx > 0 { model.keepAndNext() } else { model.trashCurrent() }
                        swipeOffset = 0
                    }
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { swipeOffset = 0 }
                }
            }
    }

    private var headerContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Titel über die volle Breite, bis zu zwei Zeilen, bei Bedarf etwas kleiner
            HStack(alignment: .top, spacing: 10) {
                Text(model.currentTrack.map { model.title(for: $0) } ?? tr("Kein Track gewählt", "No track selected"))
                    .font(Theme.title(24))
                    .tracking(-0.5)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // „…“-Menü: Notiz und Tags, Bewerten, Kategorien, Papierkorb
                if let track = model.currentTrack {
                    TrackMenuButton(size: 32) {
                        TrackMenuItems(track: track) { editingTrack = track }
                    }
                    .padding(.top, 2)
                }
            }

            // Interpret links, BPM und Tonart rechts
            HStack(alignment: .center, spacing: 10) {
                Text(model.currentTrack.flatMap { model.artist(for: $0) } ?? " ")
                    .font(Theme.title(19, weight: .medium))
                    .foregroundStyle(Theme.textBody)
                    .minimumScaleFactor(0.85)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                bpmBadge
                if let key = model.currentInfo?.camelot {
                    CamelotBadge(key: key)
                }
            }
            .frame(minHeight: 30)

            // Eigene Notiz zum Track
            if let note = model.currentInfo?.note {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "note.text")
                        .font(.caption)
                        .foregroundStyle(Theme.neonPink)
                    Text(note)
                        .font(.subheadline.italic())
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(2)
                }
            }
        }
        // Langes Drücken auf Titel, Interpret, BPM oder Notiz öffnet das Bearbeiten-Fenster
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.45) {
            guard let track = model.currentTrack else { return }
            Haptics.impact()
            editingTrack = track
        }
    }

    /// Lautheit, True Peak und Korrektur zur Ziel-Lautheit.
    @ViewBuilder
    private var loudnessRow: some View {
        if let info = model.currentInfo, let lufs = info.lufs {
            let target = model.settings.loudnessTarget
            let correction = target - lufs
            HStack(spacing: 8) {
                LoudnessChip(label: "LUFS", value: String(format: "%.1f", lufs), critical: false)
                if let tp = info.truePeak {
                    LoudnessChip(label: "TP", value: String(format: "%+.1f", tp), critical: info.isPeakCritical)
                }
                // Antippen schaltet den Lautheitsausgleich ein/aus
                Button {
                    model.settings.normalizeLoudness.toggle()
                } label: {
                    let on = model.settings.normalizeLoudness
                    // Eingeschaltet: tatsächlich angewendeter Wert (Anheben ist durch den True Peak begrenzt)
                    let shown = on ? (model.normalizationGain(for: model.currentID) ?? correction) : correction
                    LoudnessChip(
                        label: on ? tr("Angeglichen", "Matched") : tr("Ziel \(Int(target))", "Target \(Int(target))"),
                        value: abs(shown) < 0.05 ? tr("±0,0 dB", "±0.0 dB") : String(format: "%+.1f dB", shown),
                        critical: false,
                        highlighted: on
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Lautheitsausgleich", "Loudness matching"))
                .accessibilityValue(model.settings.normalizeLoudness ? tr("an", "on") : tr("aus", "off"))
                // Nur als Warnung: Bitrate unter 320 kbps oder Verdacht auf hochgerechnete Datei
                if let quality = info.quality, quality.isLowBitrate, let bitrate = quality.bitrate {
                    LoudnessChip(label: quality.format, value: "\(bitrate) kbps", critical: true)
                } else if info.fakeHint != nil, let likely = info.spectrum?.likelyBitrate {
                    LoudnessChip(label: info.quality?.isLossy == false ? tr("Aus MP3?", "From MP3?") : "Fake?",
                                 value: "~\(likely) kbps", critical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, -6)
        } else if model.currentTrack != nil, model.loadState == .ready {
            Text(tr("Lautheit wird gemessen …", "Measuring loudness …"))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, -6)
        }
    }

    /// Kompakte BPM-Anzeige für die Kopfzeile, z. B. "122.0 BPM · TAG".
    @ViewBuilder
    private var bpmBadge: some View {
        if let bpm = model.currentInfo?.bpm {
            let pitched = bpm * (1 + model.engine.pitchPercent / 100)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(String(format: "%.1f", pitched))
                    .font(Theme.title(22))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                Text(model.currentInfo?.bpmEdited == true ? tr("BPM · MANUELL", "BPM · MANUAL") : model.currentInfo?.bpmFromTag == true ? "BPM · TAG" : tr("BPM · ANALYSE", "BPM · ANALYSIS"))
                    .font(.caption2.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(Theme.textSecondary)
            }
            .lineLimit(1)
            .fixedSize()
        } else if model.currentTrack != nil {
            Text("BPM …")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: Zeit

    private var timeRow: some View {
        VStack(spacing: 8) {
            ZStack {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let t = model.engine.currentTime
                    let d = model.engine.duration
                    HStack {
                        Text(TimeFormat.string(t))
                        Spacer()
                        Text("−" + TimeFormat.string(max(0, d - t)))
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                }
                previewToggle
            }
            if model.previewMode {
                previewRow
            }
        }
        .padding(.top, -8)
    }

    // MARK: Vorhören

    /// Schalter in der Mitte der Zeitzeile
    private var previewToggle: some View {
        @Bindable var model = model
        let on = model.previewMode
        return Button { model.previewMode.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "forward.fill" : "forward")
                Text(tr("Vorhören", "Preview"))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(on ? Theme.background : Theme.text)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(on ? Theme.neonPink : Theme.surfaceRaised))
            .overlay(Capsule().strokeBorder(on ? Color.clear : Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityLabel(tr("Vorhören", "Preview"))
        .accessibilityValue(on ? "an" : "aus")
    }

    /// Etappen INTRO ▸ BREAK ▸ DROP, Restzeit und "Ganz hören"
    private var previewRow: some View {
        HStack(spacing: 6) {
            ForEach(model.enabledPreviewStages) { stage in
                let current = model.previewStage == stage
                Button { model.previewJump(to: stage) } label: {
                    Text(stage.label)
                        .font(.caption2.weight(.heavy))
                        .tracking(0.5)
                        .foregroundStyle(current ? Theme.background : Theme.textSecondary)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(Capsule().fill(current ? Theme.neonPink : Theme.surfaceRaised))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Zu \(stage.label) springen", "Jump to \(stage.label)"))
            }

            Spacer(minLength: 4)

            if model.previewStage != nil {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text(tr("noch \(Int(model.previewRemaining.rounded(.up))) s", "\(Int(model.previewRemaining.rounded(.up))) s left"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                Button(tr("Ganz hören", "Play full")) { model.previewListenFully() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.text)
                    .padding(.leading, 4)
            } else if model.previewSuspended {
                Text(tr("ganzer Track", "full track"))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }


    // MARK: Transport

    private var transport: some View {
        HStack {
            Button { model.previous() } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(CircleIconButtonStyle(size: 48))
            Spacer()
            jumpButton(forward: false)
            Spacer()
            Button { model.togglePlay() } label: {
                Image(systemName: model.engine.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(CircleIconButtonStyle(size: 76, filled: true))
            .sensoryFeedback(.impact(weight: .light), trigger: model.engine.isPlaying)
            Spacer()
            jumpButton(forward: true)
            Spacer()
            Button { model.next() } label: { Image(systemName: "forward.end.fill") }
                .buttonStyle(CircleIconButtonStyle(size: 48))
        }
    }

    /// Tippen: um die eingestellten Beats springen. Lange drücken: zum nächsten/vorherigen Abschnitt.
    private func jumpButton(forward: Bool) -> some View {
        VStack(spacing: 1) {
            Image(systemName: forward ? "goforward" : "gobackward")
            Text(model.jumpLabel)
                .font(.system(size: 10, weight: .bold).monospacedDigit())
        }
        .font(.system(size: 56 * 0.38, weight: .semibold))
        .foregroundStyle(Theme.text)
        .frame(width: 56, height: 56)
        .background(Circle().fill(Theme.surfaceRaised))
        .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
        .contentShape(Circle())
        .onTapGesture { model.jump(forward: forward) }
        .onLongPressGesture(minimumDuration: 0.4) {
            model.jumpToSection(forward: forward)
            sectionJumpTrigger.toggle()
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: sectionJumpTrigger)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(forward ? tr("Vorspringen", "Jump forward") : tr("Zurückspringen", "Jump back"))
        .accessibilityHint(forward
                ? tr("Lange drücken springt zum nächsten Abschnitt", "Long-press to jump to the next section")
                : tr("Lange drücken springt zum vorherigen Abschnitt", "Long-press to jump to the previous section"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.jump(forward: forward) }
    }

    // MARK: Tempo

    /// Der Regler ändert immer das Tempo. Key Lock entscheidet, ob die Tonhöhe mitwandert
    /// (offen, wie am Plattenspieler) oder die Tonart erhalten bleibt (zu).
    private var pitchRow: some View {
        @Bindable var engine = model.engine
        let range = model.settings.pitchRange
        let changed = abs(engine.pitchPercent) >= 0.05
        // Alles in einer Zeile: Key Lock, Regler, Wert (mit Halbton-Hinweis), Zurücksetzen
        return HStack(spacing: 12) {
            Button { engine.keyLock.toggle() } label: {
                Image(systemName: engine.keyLock ? "lock.fill" : "lock.open")
                    .foregroundStyle(engine.keyLock ? Theme.background : Theme.text)
            }
            .buttonStyle(CircleIconButtonStyle(size: 40, filled: engine.keyLock, fillColor: Theme.neonPink))
            .sensoryFeedback(.selection, trigger: engine.keyLock)
            .accessibilityLabel("Key Lock")
            .accessibilityValue(engine.keyLock ? tr("an, Tonart bleibt gleich", "on, key stays the same") : tr("aus, Tonhöhe ändert sich mit dem Tempo", "off, pitch changes with the tempo"))

            // Pitch-Fader im Stil des Technics 1210 (Skala, Nullmarke, Mittelrastung)
            PitchFader(value: $engine.pitchPercent, range: range)
                .offset(y: 3)
                .accessibilityLabel("Tempo")

            VStack(alignment: .trailing, spacing: 1) {
                Text(Self.decimal(engine.pitchPercent, signed: true) + " %")
                    .font(.footnote.monospacedDigit().weight(.semibold))
                    .foregroundStyle(changed ? Theme.text : Theme.textSecondary)
                Text(changed ? pitchInfo(percent: engine.pitchPercent, keyLock: engine.keyLock) : "Tempo")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(changed && !engine.keyLock ? Theme.neonOrange : Theme.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: 76, alignment: .trailing)

            Button("0") { engine.pitchPercent = 0 }
                .buttonStyle(CircleIconButtonStyle(size: 40))
                .accessibilityLabel(tr("Tempo zurücksetzen", "Reset tempo"))
        }
    }

    /// Kurzer Hinweis unter dem Prozentwert: bei offenem Schloss die Tonhöhenverschiebung in Halbtönen.
    private func pitchInfo(percent: Double, keyLock: Bool) -> String {
        if keyLock { return tr("Tonart bleibt", "Key stays") }
        let semitones = 12 * log2(1 + percent / 100)
        // Kurz halten, damit der Wert in die schmale Spalte passt (vorher wurde "Tonhöhe +1,3 HT" abgeschnitten)
        return Self.decimal(semitones, signed: true) + tr(" HT", " st")
    }

    private static func decimal(_ value: Double, signed: Bool) -> String {
        var rounded: Double = (value * 10).rounded() / 10
        if rounded == 0 { rounded = 0 } // −0,0 vermeiden
        let text = String(format: signed ? "%+.1f" : "%.1f", locale: L10n.locale, rounded)
        return rounded == 0 ? text.replacingOccurrences(of: "+", with: "±") : text
    }

    // MARK: Kategorien

    /// Chips zum Zuordnen des laufenden Tracks, nur sichtbar, wenn Kategorien angelegt sind.
    @ViewBuilder
    private var categoryRow: some View {
        if !model.settings.categories.isEmpty, let track = model.currentTrack {
            let active = Set(model.store.info(track.id).categories)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.settings.categories) { category in
                        let on = active.contains(category.id)
                        Button { model.toggleCategory(category.id, for: track) } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(on ? Theme.background.opacity(0.45) : category.color)
                                    .frame(width: 8, height: 8)
                                Text(category.name)
                                    .lineLimit(1)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(on ? Theme.background : Theme.text)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Capsule().fill(on ? category.color : Theme.surfaceRaised))
                            .overlay(Capsule().strokeBorder(on ? Color.clear : Theme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .sensoryFeedback(.selection, trigger: on)
                        .accessibilityLabel(category.name)
                        .accessibilityValue(on ? tr("zugeordnet", "assigned") : tr("nicht zugeordnet", "not assigned"))
                    }
                }
            }
        }
    }

    // MARK: Bewertung, EQ, Papierkorb

    private var actionRow: some View {
        let rating = model.currentInfo?.rating ?? 0
        let hearted = model.currentInfo?.isHearted ?? false
        return HStack(spacing: 2) {
            if model.settings.ratingStyle == .heart {
                Button { model.toggleHeart() } label: {
                    Image(systemName: hearted ? "heart.fill" : "heart")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(hearted ? Theme.neonPink : Theme.textSecondary)
                        .frame(width: 56, height: 48)
                        .contentShape(Rectangle())
                        .scaleEffect(hearted ? 1.08 : 1)
                        .animation(.spring(response: 0.25, dampingFraction: 0.5), value: hearted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hearted ? tr("Herz entfernen", "Remove heart") : tr("Herz vergeben", "Add heart"))
            } else {
                ForEach(1...5, id: \.self) { star in
                    Button { model.rate(star) } label: {
                        Image(systemName: star <= rating ? "star.fill" : "star")
                            .font(.system(size: 23))
                            .foregroundStyle(star <= rating ? Theme.star : Theme.textSecondary)
                            .frame(width: isCompact ? 34 : 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("\(star) Sterne", "\(star) stars"))
                }
            }

            Spacer()

            // Mac: Lautstärkeregler (am iPhone regeln die Tasten am Gerät)
            if Platform.isMac {
                macVolumeSlider
                Spacer(minLength: 12)
            }

            // Rückgängig, EQ, Papierkorb: am Mac/iPad mit etwas Luft, auf dem iPhone eng (Platz für die Sterne)
            HStack(spacing: isCompact ? 6 : 12) {
                Button { model.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .foregroundStyle(model.canUndo ? Theme.text : Theme.textSecondary.opacity(0.5))
                }
                .buttonStyle(CircleIconButtonStyle(size: 44))
                .disabled(!model.canUndo)
                .accessibilityLabel(tr("Rückgängig", "Undo"))

                Button { showEQ = true } label: {
                    Image(systemName: "slider.vertical.3")
                        .foregroundStyle(model.engine.isEQActive ? Theme.neonPink : Theme.text)
                }
                .buttonStyle(CircleIconButtonStyle(size: 44))
                    .accessibilityLabel("Equalizer")

                Button { model.trashCurrent() } label: {
                    Image(systemName: "trash.fill").foregroundStyle(Theme.danger)
                }
                .buttonStyle(CircleIconButtonStyle(size: 44))
                .accessibilityLabel(tr("In den Papierkorb", "Move to trash"))
            }
        }
        .sensoryFeedback(.selection, trigger: rating)
        .disabled(model.currentTrack == nil)
    }
}

struct CamelotBadge: View {
    let key: String
    var compact = false

    var body: some View {
        Text(key)
            .font((compact ? Font.caption : Font.headline).monospacedDigit().weight(.bold))
            .foregroundStyle(Theme.background)
            .padding(.horizontal, compact ? 7 : 12)
            .padding(.vertical, compact ? 2 : 5)
            // In der Liste alle gleich breit (auch „12B“), damit die Spalten sauber stehen
            .frame(minWidth: compact ? 40 : 48)
            .background(Capsule().fill(Camelot.color(for: key)))
    }
}

extension Camelot {
    /// Farbe je Position im Camelot-Rad, A (Moll) etwas gedeckter.
    static func color(for key: String) -> Color {
        guard let c = components(key) else { return Theme.textSecondary }
        return Color(hue: Double(c.number - 1) / 12, saturation: c.letter == "A" ? 0.5 : 0.7, brightness: 0.95)
    }
}

/// Kleine Anzeige für Lautheitswerte, rot bei kritischem True Peak.
struct LoudnessChip: View {
    let label: String
    let value: String
    let critical: Bool
    /// Aktiv (z. B. Lautheitsausgleich an): pink gefüllt.
    var highlighted = false

    var body: some View {
        HStack(spacing: 4) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(highlighted ? Theme.background.opacity(0.75) : critical ? Theme.danger : Theme.textSecondary)
            Text(value.localizedDecimal)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(highlighted ? Theme.background : critical ? Theme.danger : Theme.text)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(highlighted ? Theme.neonPink : critical ? Theme.danger.opacity(0.15) : Theme.surfaceRaised))
        .overlay(Capsule().strokeBorder(highlighted ? Theme.neonPink : critical ? Theme.danger.opacity(0.6) : Theme.border, lineWidth: 1))
    }
}
