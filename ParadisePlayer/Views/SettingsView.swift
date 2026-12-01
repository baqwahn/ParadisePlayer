import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmEmptyTrash = false
    @State private var trashMessage: String?
    @State private var confirmExport = false
    @State private var confirmCategoryExport = false
    @State private var exportMessage: String?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Picker("Startposition", selection: $model.settings.startMode) {
                        ForEach(StartMode.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Sprungweite", selection: $model.settings.jumpBeats) {
                        Text("8 Beats").tag(8)
                        Text("16 Beats").tag(16)
                        Text("32 Beats").tag(32)
                    }
                    Picker("Pitch-Bereich", selection: $model.settings.pitchRange) {
                        Text("± 8 %").tag(8.0)
                        Text("± 16 %").tag(16.0)
                    }
                    Toggle("Am Trackende weiter", isOn: $model.settings.autoPlayNext)
                        .tint(Theme.toggleTint)
                } header: {
                    Text("Wiedergabe")
                } footer: {
                    Text("Ohne BPM-Wert springt die App 10 Sekunden statt der eingestellten Beats.")
                }

                Section {
                    Picker("Bewertung", selection: $model.settings.ratingStyle) {
                        ForEach(RatingStyle.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Bewertung")
                } footer: {
                    Text(model.settings.ratingStyle == .heart
                        ? "Herz an oder aus. Tracks ohne Herz bleiben in der Liste, aussortiert wird nur über den Papierkorb. Tracks mit 4 oder 5 Sternen erscheinen mit Herz."
                        : "Erneutes Tippen auf denselben Stern entfernt die Bewertung. Herzen erscheinen hier als 5 Sterne.")
                }

                Section {
                    Picker("Tempobereich", selection: $model.settings.minBPM) {
                        Text("70–140").tag(70.0)
                        Text("80–160").tag(80.0)
                        Text("85–170").tag(85.0)
                        Text("90–180").tag(90.0)
                    }
                } header: {
                    Text("BPM-Analyse")
                } footer: {
                    Text("Gilt nur für Tracks ohne BPM-Tag. Werte aus den Tags (z. B. von Mixed In Key) haben immer Vorrang.")
                }

                Section {
                    Picker(selection: $model.settings.waveformPalette) {
                        ForEach(WaveformPalette.allCases) { palette in
                            PaletteRow(palette: palette).tag(palette)
                        }
                    } label: {
                        HStack {
                            Text("Farben")
                            Spacer()
                            PaletteSwatches(palette: model.settings.waveformPalette)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Toggle("Abschnitte anzeigen", isOn: $model.settings.showCuePoints)
                        .tint(Theme.toggleTint)
                } header: {
                    Text("Wellenform")
                } footer: {
                    Text("Bass, Mitten und Höhen in eigenen Farben. Die vierte Farbe ist die LUFS-Linie. Abschnitte markieren automatisch BEAT, BREAK, DROP und OUTRO. Lange auf die Sprungtasten drücken springt zum nächsten Abschnitt, auch wenn die Marker ausgeblendet sind.")
                }

                Section {
                    Picker("Ziel-Lautheit", selection: $model.settings.loudnessTarget) {
                        Text("−9 LUFS (Club)").tag(-9.0)
                        Text("−12 LUFS (Radio)").tag(-12.0)
                        Text("−14 LUFS (Spotify, YouTube)").tag(-14.0)
                        Text("−16 LUFS (Apple Music)").tag(-16.0)
                        Text("−23 LUFS (EBU R 128)").tag(-23.0)
                    }
                    Toggle("LUFS-Verlauf in der Wellenform", isOn: $model.settings.showLoudnessCurve)
                        .tint(Theme.toggleTint)
                } header: {
                    Text("Lautheit")
                } footer: {
                    Text("Gemessen nach ITU-R BS.1770. Die App zeigt an, um wie viel ein Track auf das Ziel angehoben oder abgesenkt werden müsste. True Peak über −1 dBTP wird rot markiert, Übersteuerungen erscheinen in der Wellenform als rote Striche.")
                }

                Section {
                    previewPicker("Intro", selection: $model.settings.previewIntro)
                    previewPicker("Break", selection: $model.settings.previewBreak)
                    previewPicker("Drop", selection: $model.settings.previewDrop)
                } header: {
                    Text("Vorhören")
                } footer: {
                    Text("Spielt jeden Track automatisch an Intro, Break und Drop an und geht dann zum nächsten. Ohne erkannte Abschnitte werden feste Stellen genutzt (40 % und 70 % der Laufzeit). Einschalten über „Vorhören“ unter der Wellenform.")
                }

                Section {
                    NavigationLink {
                        CategoriesView()
                    } label: {
                        HStack {
                            Text("Kategorien verwalten")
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
                    Text("Kategorien")
                } footer: {
                    Text("Eigene Kategorien zum Einsortieren, z. B. Radio-Channels oder DJ-Sets. Zuordnen im Player oder lange auf einen Track in der Liste drücken.")
                }

                Section {
                    let count = model.exportCandidates.count
                    LabeledContent(model.settings.ratingStyle == .heart ? "Tracks mit Herz" : "Tracks mit 5 Sternen",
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
                        Button("Auswahl exportieren") { confirmExport = true }
                            .disabled(count == 0)
                        if !model.settings.categories.isEmpty {
                            Button("Nach Kategorien exportieren (\(model.categoryExportCandidates.count))") {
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
                    Text("Legt die Tracks im Unterordner „_Auswahl“ deines Musikordners ab. Bereits vorhandene Dateien werden übersprungen. Tracks, die nur in iCloud liegen, werden dafür vorher geladen. In der App korrigierte Titel, Interpreten, BPM und Tonarten werden in die exportierte Datei geschrieben (MP3 und M4A, bei M4A ohne Tonart). Auch bei schon vorhandenen Dateien.")
                }

                Section {
                    if let name = model.folder.rootURL?.lastPathComponent {
                        LabeledContent("Ordner", value: name)
                    }
                    Button("Papierkorb leeren", role: .destructive) { confirmEmptyTrash = true }
                    if let trashMessage {
                        Text(trashMessage).foregroundStyle(Theme.textSecondary)
                    }
                } header: {
                    Text("Papierkorb")
                } footer: {
                    Text("Aussortierte Tracks landen im Unterordner „_Papierkorb“ deines Musikordners und können dort bis zum Leeren wiederhergestellt werden.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .confirmationDialog("\(model.exportCandidates.count) Tracks nach „_Auswahl“ exportieren", isPresented: $confirmExport, titleVisibility: .visible) {
                Button("Kopieren") {
                    exportMessage = nil
                    Task { exportMessage = await model.exportSelection(move: false) }
                }
                Button("Verschieben") {
                    exportMessage = nil
                    Task { exportMessage = await model.exportSelection(move: true) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Kopieren lässt die Tracks zusätzlich in der Liste. Verschieben nimmt sie aus der Liste heraus.")
            }
            .confirmationDialog("\(model.categoryExportCandidates.count) Tracks nach Kategorien exportieren", isPresented: $confirmCategoryExport, titleVisibility: .visible) {
                Button("Kopieren") {
                    exportMessage = nil
                    Task { exportMessage = await model.exportCategories(move: false) }
                }
                Button("Verschieben") {
                    exportMessage = nil
                    Task { exportMessage = await model.exportCategories(move: true) }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Jede Kategorie bekommt einen eigenen Ordner in „_Auswahl“. Tracks mit mehreren Kategorien landen in jedem dieser Ordner.")
            }
            .confirmationDialog("Alle Dateien im Papierkorb endgültig löschen?", isPresented: $confirmEmptyTrash, titleVisibility: .visible) {
                Button("Endgültig löschen", role: .destructive) {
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
            Text("Aus").tag(0)
            Text("10 s").tag(10)
            Text("15 s").tag(15)
            Text("20 s").tag(20)
            Text("30 s").tag(30)
        }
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
