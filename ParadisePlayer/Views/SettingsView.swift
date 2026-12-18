import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmEmptyTrash = false
    @State private var trashMessage: String?
    @State private var confirmExport = false
    @State private var confirmCategoryExport = false
    @State private var confirmEvictAll = false
    @State private var exportMessage: String?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Startposition", "Start position"), selection: $model.settings.startMode) {
                        ForEach(StartMode.allCases) { Text($0.label).tag($0) }
                    }
                    Picker(tr("Sprungweite", "Jump length"), selection: $model.settings.jumpBeats) {
                        Text(tr("8 Beats", "8 beats")).tag(8)
                        Text(tr("16 Beats", "16 beats")).tag(16)
                        Text(tr("32 Beats", "32 beats")).tag(32)
                    }
                    Picker(tr("Pitch-Bereich", "Pitch range"), selection: $model.settings.pitchRange) {
                        Text("± 8 %").tag(8.0)
                        Text("± 16 %").tag(16.0)
                    }
                    Toggle(tr("Am Trackende weiter", "Continue at end of track"), isOn: $model.settings.autoPlayNext)
                        .tint(Theme.toggleTint)
                    Toggle(tr("Nach dem Bewerten weiter", "Continue after rating"), isOn: $model.settings.nextAfterRating)
                        .tint(Theme.toggleTint)
                    Toggle(tr("Wischen auf dem Titel", "Swipe on title"), isOn: $model.settings.swipeOnTitle)
                        .tint(Theme.toggleTint)
                } header: {
                    Text(tr("Wiedergabe", "Playback"))
                } footer: {
                    Text(tr("Ohne BPM-Wert springt die App 10 Sekunden statt der eingestellten Beats. Wischen auf dem Titel: nach rechts behalten (Herz bzw. 5 Sterne) und weiter, nach links in den Papierkorb. Beides lässt sich rückgängig machen. Nach dem Bewerten weiter: Sterne oder Herz für den laufenden Track springen zum nächsten Track.",
                            "Without a BPM value the app jumps 10 seconds instead of the selected beats. Swipe on the title: right to keep (heart or 5 stars) and move on, left to trash. Both can be undone. Continue after rating: stars or a heart for the current track move on to the next track."))
                }

                Section {
                    Picker(selection: $model.settings.playerTheme) {
                        ForEach(PlayerTheme.allCases) { theme in
                            ThemeRow(theme: theme).tag(theme)
                        }
                    } label: {
                        HStack {
                            Text(tr("Farbschema", "Color scheme"))
                            Spacer()
                            ThemeSwatches(theme: model.settings.playerTheme)
                        }
                    }
                    #if os(iOS)
                    .pickerStyle(.navigationLink)
                    #else
                    .pickerStyle(.inline)
                    #endif
                    Picker(tr("Querformat", "Landscape"), selection: $model.settings.landscapeLayout) {
                        ForEach(LandscapeLayout.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text(tr("Ansicht", "Layout"))
                } footer: {
                    Text(tr("Farbschema: färbt Hintergrund, Karten, Knöpfe und Akzente und wählt passende Wellenform-Farben (lassen sich unter Wellenform weiter ändern). Nebeneinander: Liste links, Player rechts. Übereinander: Player oben, Liste darunter, auf dem iPhone wie hochkant mit Listenfenster.",
                            "Color scheme: colors background, cards, buttons and accents and picks matching waveform colors (still adjustable under Waveform). Side by side: list on the left, player on the right. Stacked: player on top, list below; on iPhone like portrait with the list in its own window."))
                }

                Section {
                    Picker(tr("Bewertung", "Rating"), selection: $model.settings.ratingStyle) {
                        ForEach(RatingStyle.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text(tr("Bewertung", "Rating"))
                } footer: {
                    Text(model.settings.ratingStyle == .heart
                        ? tr("Herz an oder aus. Tracks ohne Herz bleiben in der Liste, aussortiert wird nur über den Papierkorb. Tracks mit 4 oder 5 Sternen erscheinen mit Herz.", "Heart on or off. Tracks without a heart stay in the list, tracks are only removed via the trash. Tracks with 4 or 5 stars show a heart.")
                        : tr("Erneutes Tippen auf denselben Stern entfernt die Bewertung. Herzen erscheinen hier als 5 Sterne.", "Tapping the same star again removes the rating. Hearts show up as 5 stars here."))
                }

                Section {
                    Picker(tr("Tempobereich", "Tempo range"), selection: $model.settings.minBPM) {
                        Text("70–140").tag(70.0)
                        Text("80–160").tag(80.0)
                        Text("85–170").tag(85.0)
                        Text("90–180").tag(90.0)
                    }
                    Toggle(tr("Tempo vorab im Hintergrund messen", "Measure tempo in the background"), isOn: $model.settings.preloadBPM)
                        .tint(Theme.toggleTint)
                        .onChange(of: model.settings.preloadBPM) { _, on in
                            if on { model.startPreload() }
                        }
                    Toggle(tr("Wellenform und LUFS vorab berechnen", "Calculate waveform and LUFS in advance"), isOn: $model.settings.preloadAnalysis)
                        .tint(Theme.toggleTint)
                        .onChange(of: model.settings.preloadAnalysis) { _, on in
                            if on { model.startPreload() }
                        }
                } header: {
                    Text(tr("BPM-Analyse", "BPM analysis"))
                } footer: {
                    Text(tr("Gilt nur für Tracks ohne BPM-Tag. Werte aus den Tags (z. B. von Mixed In Key) haben immer Vorrang. Tags aller geladenen Tracks liest die App immer vorab; mit den Schaltern misst sie zusätzlich das Tempo aller Tracks ohne BPM-Tag und berechnet Wellenform und LUFS vorab, einen Track nach dem anderen (am Mac etwa 2–4 s je Track, ca. 200 KB Speicher je Track).", "Only applies to tracks without a BPM tag. Values from tags (e.g. from Mixed In Key) always take priority. The app always reads the tags of all downloaded tracks in advance; with the switches it also measures the tempo of all tracks without a BPM tag and calculates waveform and LUFS in advance, one track after another (on a Mac about 2–4 s per track, about 200 KB of storage per track)."))
                }

                Section {
                    Picker(selection: $model.settings.waveformPalette) {
                        ForEach(WaveformPalette.allCases) { palette in
                            PaletteRow(palette: palette).tag(palette)
                        }
                    } label: {
                        HStack {
                            Text(tr("Farben", "Colors"))
                            Spacer()
                            PaletteSwatches(palette: model.settings.waveformPalette)
                        }
                    }
                    #if os(iOS)
                    .pickerStyle(.navigationLink)
                    #else
                    .pickerStyle(.inline)
                    #endif
                    Toggle(tr("Peak-Anzeige am Rand", "Peak marks at the edge"), isOn: $model.settings.showPeakMarks)
                        .tint(Theme.toggleTint)
                    Toggle(tr("Cue-Pads A–H", "Cue pads A–H"), isOn: $model.settings.showHotCues)
                        .tint(Theme.toggleTint)
                    if model.settings.showHotCues {
                        Toggle(tr("Cues automatisch vorbelegen", "Pre-fill cues automatically"), isOn: $model.settings.autoHotCues)
                            .tint(Theme.toggleTint)
                        Toggle(tr("Cues einrasten", "Snap cues"), isOn: $model.settings.snapHotCues)
                            .tint(Theme.toggleTint)
                    }
                    Toggle(tr("Abschnitte anzeigen", "Show sections"), isOn: $model.settings.showCuePoints)
                        .tint(Theme.toggleTint)
                    Toggle(tr("Beatraster im Zoom", "Beat grid when zoomed"), isOn: $model.settings.showBeatGrid)
                        .tint(Theme.toggleTint)
                } header: {
                    Text(tr("Wellenform", "Waveform"))
                } footer: {
                    Text(tr("Bass, Mitten und Höhen in eigenen Farben. Die vierte Farbe ist die LUFS-Linie. Abschnitte markieren automatisch BEAT, BREAK, DROP und OUTRO. Lange auf die Sprungtasten drücken springt zum nächsten Abschnitt, auch wenn die Marker ausgeblendet sind. Cue-Pads: leeres Pad antippen setzt einen Cue an der aktuellen Stelle (eingerastet auf Abschnitt, Takt oder im starken Zoom auf den Schlag), belegtes Pad springt dorthin, lange drücken löscht. Automatisch vorbelegt: A erster Beat, B Break, C Drop, D Outro.", "Bass, mids and highs in their own colors. The fourth color is the LUFS line. Sections mark BEAT, BREAK, DROP and OUTRO automatically. Long-press the jump buttons to jump to the next section, even when the markers are hidden. Cue pads: tap an empty pad to set a cue at the current position (snapped to a section, bar or, when zoomed in, a beat), tap a set pad to jump there, long-press to delete. Pre-filled automatically: A first beat, B break, C drop, D outro."))
                }

                Section {
                    Picker(tr("Ziel-Lautheit", "Target loudness"), selection: $model.settings.loudnessTarget) {
                        Text("−9 LUFS (Club)").tag(-9.0)
                        Text("−12 LUFS (Radio)").tag(-12.0)
                        Text("−14 LUFS (Spotify, YouTube)").tag(-14.0)
                        Text("−16 LUFS (Apple Music)").tag(-16.0)
                        Text("−23 LUFS (EBU R 128)").tag(-23.0)
                    }
                    Toggle(tr("Lautheit beim Abspielen angleichen", "Match loudness during playback"), isOn: $model.settings.normalizeLoudness)
                        .tint(Theme.toggleTint)
                    Toggle(tr("LUFS-Verlauf in der Wellenform", "LUFS curve in the waveform"), isOn: $model.settings.showLoudnessCurve)
                        .tint(Theme.toggleTint)
                } header: {
                    Text(tr("Lautheit", "Loudness"))
                } footer: {
                    Text(tr("Gemessen nach ITU-R BS.1770. Die App zeigt an, um wie viel ein Track auf das Ziel angehoben oder abgesenkt werden müsste. True Peak über −1 dBTP wird rot markiert, Übersteuerungen erscheinen in der Wellenform als rote Striche.", "Measured according to ITU-R BS.1770. The app shows how much a track would need to be raised or lowered to reach the target. True peak above −1 dBTP is marked red, clipping shows up as red lines in the waveform."))
                }

                Section {
                    Toggle(tr("Tracks aus iCloud vorab laden", "Download tracks from iCloud in advance"), isOn: $model.settings.preloadDownloads)
                        .tint(Theme.toggleTint)
                        .onChange(of: model.settings.preloadDownloads) { _, on in
                            if on { model.downloadTracks(model.tracks) }
                        }
                    Toggle(tr("Bewertete Tracks danach auslagern", "Remove rated tracks from device afterwards"), isOn: $model.settings.evictAfterRating)
                        .tint(Theme.toggleTint)
                    LabeledContent(tr("Nur in iCloud", "Only in iCloud"),
                                   value: tr("\(model.cloudOnlyCount) Tracks", "\(model.cloudOnlyCount) tracks"))
                    LabeledContent(tr("Auf diesem Gerät", "On this device"),
                                   value: tr("\(model.tracks.count - model.cloudOnlyCount) Tracks", "\(model.tracks.count - model.cloudOnlyCount) tracks"))
                    Button(tr("Alle Tracks auslagern", "Remove all tracks from this device")) {
                        confirmEvictAll = true
                    }
                    .disabled(model.tracks.count == model.cloudOnlyCount)
                } header: {
                    Text("iCloud")
                } footer: {
                    Text(tr("Vorab laden holt alle Tracks, die nur in iCloud liegen, aufs Gerät, damit sie sofort spielen und vorab analysiert werden können. Ob über Mobilfunk geladen wird, legt die iCloud-Drive-Einstellung des Systems fest. Auslagern gibt den Speicher auf dem Gerät wieder frei, sobald du nach einer Bewertung weiterspringst; die Datei bleibt in iCloud und wird bei Bedarf neu geladen. Einzelne Ordner, Herz-Tracks oder Suchergebnisse lassen sich über das Ordner-Menü über der Liste laden oder auslagern.",
                            "Downloading in advance brings all tracks that are only in iCloud onto this device, so they play instantly and can be analyzed in advance. Whether cellular data is used depends on the system's iCloud Drive setting. Removing frees up space on this device as soon as you move on after rating a track; the file stays in iCloud and is downloaded again when needed. Single folders, heart tracks or search results can be downloaded or removed via the folder menu above the list."))
                }

                Section {
                    previewPicker("Intro", selection: $model.settings.previewIntro)
                    previewPicker("Break", selection: $model.settings.previewBreak)
                    previewPicker("Drop", selection: $model.settings.previewDrop)
                } header: {
                    Text(tr("Vorhören", "Preview"))
                } footer: {
                    Text(tr("Spielt jeden Track automatisch an Intro, Break und Drop an und geht dann zum nächsten. Ohne erkannte Abschnitte werden feste Stellen genutzt (40 % und 70 % der Laufzeit). Einschalten über „Vorhören“ unter der Wellenform.", "Plays each track briefly at the intro, break and drop, then moves on to the next one. Without detected sections, fixed positions are used (40 % and 70 % of the duration). Turn it on with “Preview” below the waveform."))
                }

                Section {
                    NavigationLink {
                        CategoriesView()
                    } label: {
                        HStack {
                            Text(tr("Kategorien verwalten", "Manage categories"))
                            Spacer()
                            HStack(spacing: 3) {
                                ForEach(model.settings.categories.prefix(6)) { category in
                                    Circle().fill(category.color).frame(width: 9, height: 9)
                                }
                            }
                            Text("\(model.settings.categories.count)")
                                .foregroundStyle(Theme.textSecondary)
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text(tr("Kategorien", "Categories"))
                } footer: {
                    Text(tr("Eigene Kategorien zum Einsortieren, z. B. Radio-Channels oder DJ-Sets. Zuordnen im Player oder lange auf einen Track in der Liste drücken.", "Your own categories for sorting, e.g. radio channels or DJ sets. Assign them in the player or long-press a track in the list."))
                }

                Section {
                    let count = model.exportCandidates.count
                    LabeledContent(model.settings.ratingStyle == .heart ? tr("Tracks mit Herz", "Tracks with heart") : tr("Tracks mit 5 Sternen", "Tracks with 5 stars"),
                                   value: "\(count)")
                    if let progress = model.exportProgress {
                        HStack(spacing: 10) {
                            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                                .tint(Theme.neonPink)
                            Text("\(progress.done)/\(progress.total)")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } else {
                        Button(tr("Auswahl exportieren", "Export selection")) { confirmExport = true }
                            .disabled(count == 0)
                        if !model.settings.categories.isEmpty {
                            Button(tr("Nach Kategorien exportieren (\(model.categoryExportCandidates.count))", "Export by category (\(model.categoryExportCandidates.count))")) {
                                confirmCategoryExport = true
                            }
                            .disabled(model.categoryExportCandidates.isEmpty)
                        }
                    }
                    if let exportMessage {
                        Text(exportMessage).foregroundStyle(Theme.textSecondary)
                    }
                } header: {
                    Text("Export")
                } footer: {
                    Text(tr("Legt die Tracks im Unterordner „_Auswahl“ deines Musikordners ab. Bereits vorhandene Dateien werden übersprungen. Tracks, die nur in iCloud liegen, werden dafür vorher geladen. In der App korrigierte Titel, Interpreten, BPM und Tonarten werden in die exportierte Datei geschrieben (MP3 und M4A, bei M4A ohne Tonart), bei MP3 auch die Bewertung. Auch bei schon vorhandenen Dateien.", "Puts the tracks into the “_Selection” subfolder of your music folder. Files that are already there are skipped. Tracks stored only in iCloud are downloaded first. Titles, artists, BPM and keys corrected in the app are written to the exported file (MP3 and M4A, M4A without key), for MP3 also the rating. This also applies to files that are already there."))
                }

                if Platform.showsKeyboardHelp {
                    Section {
                        ForEach(PlayerKeyCommands.help, id: \.0) { key, action in
                            LabeledContent(action) {
                                Text(key)
                                    .font(.callout.monospaced().weight(.semibold))
                                    .foregroundStyle(Theme.text)
                            }
                        }
                    } header: {
                        Text(tr("Tastaturkürzel", "Keyboard shortcuts"))
                    }
                }

                Section {
                    if let name = model.folder.rootURL?.lastPathComponent {
                        LabeledContent(tr("Ordner", "Folder"), value: name)
                    }
                    Button(tr("Papierkorb leeren", "Empty trash"), role: .destructive) { confirmEmptyTrash = true }
                    if let trashMessage {
                        Text(trashMessage).foregroundStyle(Theme.textSecondary)
                    }
                } header: {
                    Text(tr("Papierkorb", "Trash"))
                } footer: {
                    Text(tr("Aussortierte Tracks landen im Unterordner „_Papierkorb“ deines Musikordners und können dort bis zum Leeren wiederhergestellt werden.", "Removed tracks go to the “_Trash” subfolder of your music folder and can be restored from there until you empty it."))
                }

                Section {
                    Link(destination: AppInfo.guideURL) {
                        HStack {
                            Label(tr("Anleitung", "User guide"), systemImage: "book")
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    LabeledContent(tr("Version", "Version"), value: AppInfo.version)
                } header: {
                    Text(tr("Hilfe", "Help"))
                } footer: {
                    Text(tr("Die Anleitung beschreibt alle Funktionen mit Bildern und öffnet sich im Browser.", "The guide describes every feature with pictures and opens in your browser."))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(tr("Einstellungen", "Settings"))
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Fertig", "Done")) { dismiss() }
                }
            }
            .confirmationDialog(tr("\(model.exportCandidates.count) Tracks nach „_Auswahl“ exportieren", "Export \(model.exportCandidates.count) tracks to “_Selection”"), isPresented: $confirmExport, titleVisibility: .visible) {
                Button(tr("Kopieren", "Copy")) {
                    exportMessage = nil
                    Task { exportMessage = await model.exportSelection(move: false) }
                }
                Button(tr("Verschieben", "Move")) {
                    exportMessage = nil
                    Task { exportMessage = await model.exportSelection(move: true) }
                }
                Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("Kopieren lässt die Tracks zusätzlich in der Liste. Verschieben nimmt sie aus der Liste heraus.", "Copy keeps the tracks in the list as well. Move removes them from the list."))
            }
            .confirmationDialog(tr("\(model.categoryExportCandidates.count) Tracks nach Kategorien exportieren", "Export \(model.categoryExportCandidates.count) tracks by category"), isPresented: $confirmCategoryExport, titleVisibility: .visible) {
                Button(tr("Kopieren", "Copy")) {
                    exportMessage = nil
                    Task { exportMessage = await model.exportCategories(move: false) }
                }
                Button(tr("Verschieben", "Move")) {
                    exportMessage = nil
                    Task { exportMessage = await model.exportCategories(move: true) }
                }
                Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("Jede Kategorie bekommt einen eigenen Ordner in „_Auswahl“. Tracks mit mehreren Kategorien landen in jedem dieser Ordner.", "Each category gets its own folder in “_Selection”. Tracks with several categories end up in each of these folders."))
            }
            .confirmationDialog(tr("Alle Tracks von diesem Gerät auslagern?", "Remove all tracks from this device?"),
                                isPresented: $confirmEvictAll, titleVisibility: .visible) {
                Button(tr("Alle auslagern", "Remove all")) {
                    model.settings.preloadDownloads = false
                    model.evictTracks(model.tracks)
                }
                Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("Die Dateien bleiben in iCloud und auf deinen anderen Geräten. Hier werden sie bei Bedarf neu geladen. „Vorab laden“ wird dafür ausgeschaltet.",
                        "The files stay in iCloud and on your other devices and are downloaded again here when needed. “Download in advance” is turned off for this."))
            }
            .confirmationDialog(tr("Alle Dateien im Papierkorb endgültig löschen?", "Permanently delete all files in the trash?"), isPresented: $confirmEmptyTrash, titleVisibility: .visible) {
                Button(tr("Endgültig löschen", "Delete permanently"), role: .destructive) {
                    trashMessage = model.emptyTrash()
                }
            }
        }
    }
}

extension SettingsView {
    /// Auswahl der Etappendauer: Aus, 10, 15, 20, 30 Sekunden
    func previewPicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            Text(tr("Aus", "Off")).tag(0)
            Text("10 s").tag(10)
            Text("15 s").tag(15)
            Text("20 s").tag(20)
            Text("30 s").tag(30)
        }
    }
}

/// Vorschau eines Farbschemas: Hintergrund mit Knopf und Akzent.
struct ThemeSwatches: View {
    let theme: PlayerTheme
    var body: some View {
        let c = theme.colors
        HStack(spacing: 4) {
            Circle().fill(c.surfaceRaised).frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(c.border, lineWidth: 1))
            Circle().fill(c.playFill).frame(width: 14, height: 14)
            Capsule().fill(c.accent).frame(width: 14, height: 5)
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(Capsule().fill(c.background))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
    }
}

/// Zeile in der Auswahl der Farbschemata.
struct ThemeRow: View {
    let theme: PlayerTheme
    var body: some View {
        HStack(spacing: 14) {
            ThemeSwatches(theme: theme)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.label)
                Text(theme.subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Vier kleine Farbpunkte: Bass, Mitten, Höhen, LUFS-Linie.
struct PaletteSwatches: View {
    let palette: WaveformPalette
    var body: some View {
        HStack(spacing: 4) {
            ForEach([palette.bass, palette.mid, palette.high], id: \.self) { color in
                Capsule().fill(color).frame(width: 14, height: 14)
            }
            Capsule().fill(palette.curve).frame(width: 14, height: 3)
        }
    }
}

/// Zeile in der Farbauswahl: Name, Beschreibung und Mini-Wellenform.
struct PaletteRow: View {
    let palette: WaveformPalette
    var body: some View {
        HStack(spacing: 14) {
            MiniWave(palette: palette)
                .frame(width: 64, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(palette.label)
                Text(palette.subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Kleine Vorschau-Wellenform in den Farben des Schemas.
struct MiniWave: View {
    let palette: WaveformPalette
    private let heights: [CGFloat] = [0.5, 0.9, 0.7, 1.0, 0.4, 0.85, 0.95, 0.6, 0.3, 0.8, 1.0, 0.75]

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(heights.count)
            let mid = size.height / 2
            for (i, h) in heights.enumerated() {
                let x = CGFloat(i) * step
                let w = step * 0.7
                for (scale, color) in [(CGFloat(1.0), palette.bass), (CGFloat(0.6), palette.mid), (CGFloat(0.3), palette.high)] {
                    let hh = h * mid * scale
                    context.fill(Path(CGRect(x: x, y: mid - hh, width: w, height: hh * 2)), with: .color(color))
                }
            }
            var line = Path()
            line.move(to: CGPoint(x: 0, y: size.height * 0.35))
            line.addCurve(to: CGPoint(x: size.width, y: size.height * 0.3),
                          control1: CGPoint(x: size.width * 0.35, y: size.height * 0.15),
                          control2: CGPoint(x: size.width * 0.65, y: size.height * 0.55))
            context.stroke(line, with: .color(palette.curve), lineWidth: 1.5)
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
    }
}
