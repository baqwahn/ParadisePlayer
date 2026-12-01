import SwiftUI

/// Titel, Interpret, BPM und Tonart von Hand korrigieren.
/// Die Werte gelten in der App und werden beim Export in die exportierte Datei geschrieben.
struct EditTagsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var title = ""
    @State private var artist = ""
    @State private var bpmText = ""
    @State private var camelot: String?
    @State private var loaded = false
    @State private var initialBPMText = ""
    @FocusState private var focused: Field?

    private enum Field { case title, artist, bpm }

    private var info: TrackInfo { model.store.info(track.id) }

    private var exportHint: String {
        switch track.url.pathExtension.lowercased() {
        case "mp3": "Beim Export werden die Korrekturen in die exportierte Datei geschrieben."
        case "m4a", "aac", "mp4": "Beim Export werden Titel, Interpret und BPM in die exportierte Datei geschrieben. Die Tonart hat in M4A kein Standardfeld."
        default: "Dieses Format kann die App nicht beschreiben, die Korrekturen gelten nur in der App."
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
                    TextField("Titel", text: $title, axis: .vertical)
                        .focused($focused, equals: .title)
                        .lineLimit(1...3)
                        .submitLabel(.next)
                    TextField("Interpret", text: $artist)
                        .focused($focused, equals: .artist)
                        .textInputAutocapitalization(.words)
                } header: {
                    label("Titel und Interpret", edited: info.titleEdited || info.artistEdited)
                } footer: {
                    Text(track.fileName)
                        .lineLimit(2)
                }

                Section {
                    HStack(spacing: 10) {
                        TextField("z. B. 124", text: $bpmText)
                            .focused($focused, equals: .bpm)
                            .keyboardType(.decimalPad)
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
                         ? "Bitte einen Wert zwischen 40 und 250 eingeben."
                         : "Leer lassen, um das Tempo neu analysieren zu lassen. ÷2 und ×2 helfen bei halbem oder doppeltem Tempo.")
                }

                Section {
                    keyGrid
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                } header: {
                    label("Tonart (Camelot)", edited: info.keyEdited)
                } footer: {
                    Text("A = Moll, B = Dur. Nochmal tippen entfernt die Tonart.\n\n" + exportHint)
                }

                if info.hasEdits {
                    Section {
                        Button(role: .destructive) {
                            model.resetEdits(for: track)
                            dismiss()
                        } label: {
                            Label("Korrekturen verwerfen, Tags neu lesen", systemImage: "arrow.uturn.backward")
                        }
                    } footer: {
                        Text("Die Originaldatei im Sichtungsordner wird nie verändert.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Tags bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { save() }
                        .fontWeight(.semibold)
                        .disabled(bpmInvalid)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { focused = nil }
                }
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
                Text("MANUELL")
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
    }

    private func save() {
        // Unveränderte Eingabe behält den genauen gespeicherten Wert (keine Rundung, kein "manuell")
        let bpm = bpmText == initialBPMText ? info.bpm : parsedBPM
        model.applyEdits(for: track, title: title, artist: artist, bpm: bpm, camelot: camelot)
        dismiss()
    }

    private func format(_ bpm: Double) -> String {
        let rounded = (bpm * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(format: "%.0f", rounded) : String(format: "%g", rounded)
    }
}
