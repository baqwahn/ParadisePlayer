import SwiftUI

/// Notiz schreiben sowie Titel, Interpret, BPM und Tonart von Hand korrigieren.
/// Die Werte gelten in der App und werden beim Export in die exportierte Datei geschrieben.
struct EditTagsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var title = ""
    @State private var artist = ""
    @State private var bpmText = ""
    @State private var camelot: String?
    @State private var note = ""
    @State private var loaded = false
    @State private var initialBPMText = ""
    @FocusState private var focused: Field?

    private enum Field { case note, title, artist, bpm }

    private var info: TrackInfo { model.store.info(track.id) }

    private var exportHint: String {
        switch track.url.pathExtension.lowercased() {
        case "mp3": tr("Beim Export werden die Korrekturen in die exportierte Datei geschrieben.", "When exporting, your corrections are written to the exported file.")
        case "m4a", "aac", "mp4": tr("Beim Export werden Titel, Interpret und BPM in die exportierte Datei geschrieben. Die Tonart hat in M4A kein Standardfeld.", "When exporting, title, artist and BPM are written to the exported file. M4A has no standard field for the key.")
        default: tr("Dieses Format kann die App nicht beschreiben, die Korrekturen gelten nur in der App.", "The app cannot write tags to this format, the corrections only apply in the app.")
        }
    }

    /// Eingabe mit Komma oder Punkt, gültig zwischen 40 und 250 BPM.
    private var parsedBPM: Double? {
        let cleaned = bpmText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), (40...250).contains(value) else { return nil }
        return value
    }

    private var bpmInvalid: Bool {
        !bpmText.trimmingCharacters(in: .whitespaces).isEmpty && parsedBPM == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("z. B. gut als Opener, Vocals zu laut", "e.g. good opener, vocals too loud"),
                              text: $note, axis: .vertical)
                        .focused($focused, equals: .note)
                        .lineLimit(1...4)
                } header: {
                    Text(tr("Notiz", "Note"))
                } footer: {
                    Text(tr("Nur in der App, erscheint im Player und in der Liste.", "Only in the app, shown in the player and the list."))
                }

                Section {
                    TextField(tr("Titel", "Title"), text: $title, axis: .vertical)
                        .focused($focused, equals: .title)
                        .lineLimit(1...3)
                        .submitLabel(.next)
                    TextField(tr("Interpret", "Artist"), text: $artist)
                        .focused($focused, equals: .artist)
                        .capitalizeWords()
                } header: {
                    label(tr("Titel und Interpret", "Title and artist"), edited: info.titleEdited || info.artistEdited)
                } footer: {
                    Text([track.fileName,
                          info.quality?.label,
                          info.spectrum.map { tr("Höhen bis \($0.cutoffLabel)", "Highs up to \($0.cutoffLabel)") + (info.fakeHint.map { " · " + $0 } ?? "") }]
                        .compactMap { $0 }.joined(separator: "\n"))
                        .lineLimit(3)
                }

                Section {
                    HStack(spacing: 10) {
                        TextField(tr("z. B. 124", "e.g. 124"), text: $bpmText)
                            .focused($focused, equals: .bpm)
                            .decimalKeyboard()
                            .font(.title3.monospacedDigit())
                            .foregroundStyle(bpmInvalid ? Theme.danger : Theme.text)
                        Text("BPM")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 8)
                        bpmButton("÷2", factor: 0.5)
                        bpmButton("×2", factor: 2)
                    }
                } header: {
                    label("Tempo", edited: info.bpmEdited)
                } footer: {
                    Text(bpmInvalid
                         ? tr("Bitte einen Wert zwischen 40 und 250 eingeben.", "Please enter a value between 40 and 250.")
                         : tr("Leer lassen, um das Tempo neu analysieren zu lassen. ÷2 und ×2 helfen bei halbem oder doppeltem Tempo.", "Leave empty to analyze the tempo again. ÷2 and ×2 fix half or double tempo."))
                }

                Section {
                    keyGrid
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                } header: {
                    label(tr("Tonart (Camelot)", "Key (Camelot)"), edited: info.keyEdited)
                } footer: {
                    Text(tr("A = Moll, B = Dur. Nochmal tippen entfernt die Tonart.", "A = minor, B = major. Tap again to remove the key.") + "\n\n" + exportHint)
                }

                if info.hasEdits {
                    Section {
                        Button(role: .destructive) {
                            model.resetEdits(for: track)
                            dismiss()
                        } label: {
                            Label(tr("Korrekturen verwerfen, Tags neu lesen", "Discard corrections, read tags again"), systemImage: "arrow.uturn.backward")
                        }
                    } footer: {
                        Text(tr("Die Originaldatei im Sichtungsordner wird nie verändert.", "The original file in your review folder is never changed."))
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(tr("Track bearbeiten", "Edit track"))
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Abbrechen", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Sichern", "Save")) { save() }
                        .fontWeight(.semibold)
                        .disabled(bpmInvalid)
                }
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(tr("Fertig", "Done")) { focused = nil }
                }
                #endif
            }
            .onAppear(perform: load)
            .onSubmit {
                if focused == .title { focused = .artist } else { focused = nil }
            }
        }
        .tint(Theme.neonPink)
    }

    // MARK: Bausteine

    private func label(_ text: String, edited: Bool) -> some View {
        HStack(spacing: 6) {
            Text(text)
            if edited {
                Text(tr("MANUELL", "MANUAL"))
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.background)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Theme.neonPink))
            }
        }
    }

    private func bpmButton(_ title: String, factor: Double) -> some View {
        Button(title) {
            guard let value = parsedBPM else { return }
            bpmText = format(value * factor)
        }
        .buttonStyle(.bordered)
        .font(.subheadline.weight(.semibold).monospacedDigit())
        .disabled(parsedBPM == nil)
    }

    /// Camelot-Rad als Raster: oben Moll (A), unten Dur (B), jeweils 1 bis 12.
    private var keyGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(["A", "B"], id: \.self) { letter in
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(1...12, id: \.self) { number in
                        let key = "\(number)\(letter)"
                        let selected = camelot == key
                        Button {
                            camelot = selected ? nil : key
                        } label: {
                            Text(key)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .foregroundStyle(selected ? Theme.background : Theme.text)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? Camelot.color(for: key) : Theme.surfaceRaised)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(Camelot.color(for: key).opacity(selected ? 0 : 0.6), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Laden und Sichern

    private func load() {
        guard !loaded else { return }
        loaded = true
        title = model.title(for: track)
        artist = model.artist(for: track) ?? ""
        bpmText = info.bpm.map(format) ?? ""
        initialBPMText = bpmText
        camelot = info.camelot
        note = info.note ?? ""
    }

    private func save() {
        // Unveränderte Eingabe behält den genauen gespeicherten Wert (keine Rundung, kein "manuell")
        let bpm = bpmText == initialBPMText ? info.bpm : parsedBPM
        model.applyEdits(for: track, title: title, artist: artist, bpm: bpm, camelot: camelot, note: note)
        dismiss()
    }

    private func format(_ bpm: Double) -> String {
        let rounded = (bpm * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(format: "%.0f", rounded) : String(format: "%g", rounded)
    }
}
