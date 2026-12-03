import SwiftUI

struct TrackListView: View {
    @Environment(AppModel.self) private var model
    @State private var editingTrack: Track?
    /// Track unter dem Mauszeiger (Mac/iPad): zeigt den „…“-Knopf.
    @State private var hoveredID: String?
    /// Track wurde direkt in der Liste angeklickt: Liste dann nicht verschieben.
    @State private var selectedInList: String?

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Filter", selection: $model.filter) {
                    ForEach(TrackFilter.cases(for: model.settings.ratingStyle)) {
                        Text($0.label(for: model.settings.ratingStyle)).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Button { Task { await model.reload() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Theme.surfaceRaised))
                        .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Ordner neu einlesen", "Rescan folder"))

                Menu {
                    Picker(tr("Sortierung", "Sort"), selection: $model.sort) {
                        ForEach(TrackSort.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Theme.surfaceRaised))
                        .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                if !model.settings.categories.isEmpty {
                    Menu {
                        Picker(tr("Kategorie", "Category"), selection: $model.categoryFilter) {
                            Text(tr("Alle Kategorien", "All categories")).tag(CategoryFilter.any)
                            Text(tr("Ohne Kategorie", "No category")).tag(CategoryFilter.none)
                            ForEach(model.settings.categories) { category in
                                Text(category.name).tag(CategoryFilter.category(category.id))
                            }
                        }
                    } label: {
                        let active = model.categoryFilter != .any
                        Image(systemName: active ? "tag.fill" : "tag")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(active ? Theme.background : Theme.text)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(active ? Theme.neonPink : Theme.surfaceRaised))
                            .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(tr("Nach Kategorie filtern", "Filter by category"))
                }

                // Ordner: Filter für die Liste und „Alle angezeigten verschieben nach …“
                if model.folder.rootURL != nil {
                    Menu {
                        if !model.subfolders.isEmpty {
                            Picker(tr("Anzeigen", "Show"), selection: $model.folderFilter) {
                                Text(tr("Alle Ordner", "All folders")).tag(String?.none)
                                Text(tr("Nur Hauptordner", "Main folder only")).tag(String?.some(""))
                                ForEach(model.subfolders, id: \.self) { folder in
                                    Text(folder).tag(String?.some(folder))
                                }
                            }
                        }

                        let shown = model.visibleTracks
                        Section(tr("Alle \(shown.count) angezeigten Tracks verschieben nach", "Move all \(shown.count) shown tracks to")) {
                            Button { model.moveTracks(shown, toFolder: "") } label: {
                                Label(tr("Hauptordner", "Main folder"), systemImage: "folder")
                            }
                            ForEach(model.subfolders, id: \.self) { folder in
                                Button { model.moveTracks(shown, toFolder: folder) } label: {
                                    Label(folder, systemImage: "folder")
                                }
                            }
                            Button {
                                model.newFolderRequest = shown
                                model.showNewFolderPrompt = true
                            } label: {
                                Label(tr("Neuer Ordner …", "New folder …"), systemImage: "folder.badge.plus")
                            }
                        }
                        .disabled(shown.isEmpty)
                    } label: {
                        let active = model.folderFilter != nil
                        Image(systemName: active ? "folder.fill" : "folder")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(active ? Theme.background : Theme.text)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(active ? Theme.neonPink : Theme.surfaceRaised))
                            .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(tr("Ordner", "Folders"))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            // Fortschritt beim Vorladen (Tags, BPM)
            if let progress = model.preloadProgress, progress.total > 0 {
                HStack(spacing: 8) {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                        .tint(Theme.neonPink)
                    Text(tr("\(progress.label) \(progress.done)/\(progress.total)", "\(progress.label) \(progress.done)/\(progress.total)"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize()
                    Button { model.stopPreload() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Vorladen anhalten", "Stop preloading"))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }

            ScrollViewReader { proxy in
                List(model.visibleTracks) { track in
                    row(track)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onChange(of: model.currentID) { old, id in
                    guard let id else { return }
                    // Laufender Track wurde nur in einen anderen Ordner verschoben: Liste bleibt stehen
                    if let old, (old as NSString).lastPathComponent == (id as NSString).lastPathComponent { return }
                    // Beim Anklicken in der Liste bleibt sie stehen. Nur bei Weiter/Zurück,
                    // Wischen oder automatischem Weiterspielen rollt sie zum neuen Track.
                    if id == selectedInList {
                        selectedInList = nil
                        return
                    }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .overlay { emptyOverlay }
        }
        .sheet(item: $editingTrack) { track in
            EditTagsView(track: track)
                .presentationBackground(Theme.background)
                .macSheetSize()
        }
    }

    private func row(_ track: Track) -> some View {
        let isCurrent = track.id == model.currentID
        let hovered = hoveredID == track.id
        return HStack(spacing: 8) {
            TrackRow(
                title: model.title(for: track),
                artist: model.artist(for: track),
                info: model.store.info(track.id),
                isCurrent: isCurrent,
                isCompatible: model.isCompatibleWithCurrent(track),
                isDownloaded: track.isDownloaded,
                heartMode: model.settings.ratingStyle == .heart,
                categoryColors: model.categories(of: track).map(\.color)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                selectedInList = track.id
                model.select(track)
            }

            // „…“-Knopf erscheint beim Überfahren mit der Maus (Platz ist am Mac/iPad fest reserviert,
            // damit die Zeile beim Überfahren nicht springt). Auf dem iPhone: langes Drücken.
            if Platform.showsHoverControls {
                TrackMenuButton {
                    TrackMenuItems(track: track) { editingTrack = track }
                }
                .opacity(hovered ? 1 : 0)
                .allowsHitTesting(hovered)
                .animation(.easeOut(duration: 0.12), value: hovered)
            }
        }
        .onHover { inside in
            if inside { hoveredID = track.id } else if hoveredID == track.id { hoveredID = nil }
        }
        .contextMenu {
            TrackMenuItems(track: track) { editingTrack = track }
        }
        // Aufteilung (von außen nach innen): Trennlinie ab 12 pt, Hintergrund ab 16 pt, Inhalt ab 22 pt.
        // So liegt der Hintergrund des laufenden Tracks sauber innerhalb der Trennlinien.
        .alignmentGuide(.listRowSeparatorLeading) { _ in -10 }
        .alignmentGuide(.listRowSeparatorTrailing) { d in d.width + 10 }
        .listRowInsets(EdgeInsets(top: 2, leading: 22, bottom: 2, trailing: 22))
        .listRowBackground(
            RoundedRectangle(cornerRadius: Theme.radiusField, style: .continuous)
                .fill(isCurrent ? Theme.surfaceRaised : Color.clear)
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
        )
        .listRowSeparatorTint(Theme.border)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { model.trash(track) } label: {
                Label(tr("Papierkorb", "Trash"), systemImage: "trash")
            }
            .tint(Theme.danger)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: model.settings.ratingStyle == .heart) {
            if model.settings.ratingStyle == .heart {
                let hearted = model.store.info(track.id).isHearted
                Button { model.toggleHeart(for: track) } label: {
                    Label(hearted ? tr("Herz weg", "Remove heart") : tr("Herz", "Heart"), systemImage: hearted ? "heart.slash" : "heart.fill")
                }
                .tint(Theme.neonPink)
            } else {
                ForEach([5, 4, 3], id: \.self) { stars in
                    Button { model.setRating(stars, for: track) } label: {
                        Label("\(stars)", systemImage: "star.fill")
                    }
                    .tint(stars == 5 ? Theme.neonOrange : stars == 4 ? Theme.neonPink : Theme.violet)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if model.isScanning && model.tracks.isEmpty {
            ProgressView(tr("Ordner wird gelesen …", "Reading folder …"))
                .tint(Theme.text)
                .foregroundStyle(Theme.textBody)
        } else if !model.isScanning && model.visibleTracks.isEmpty {
            ContentUnavailableView(
                model.tracks.isEmpty ? tr("Keine Tracks", "No tracks") : tr("Nichts in diesem Filter", "Nothing in this filter"),
                systemImage: "music.note.list",
                description: Text(model.tracks.isEmpty
                    ? tr("Im gewählten Ordner wurden keine Audiodateien gefunden.", "No audio files were found in the selected folder.")
                    : tr("Wähle oben einen anderen Filter.", "Choose a different filter above."))
            )
            .foregroundStyle(Theme.textBody)
        }
    }
}

struct TrackRow: View {
    let title: String
    let artist: String?
    let info: TrackInfo
    let isCurrent: Bool
    let isCompatible: Bool
    let isDownloaded: Bool
    var heartMode = false
    var categoryColors: [Color] = []

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if isCurrent {
                    Image(systemName: "waveform").foregroundStyle(Theme.neonPink)
                } else if !isDownloaded {
                    Image(systemName: "icloud").foregroundStyle(Theme.textSecondary)
                } else {
                    Color.clear
                }
            }
            .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let artist {
                        Text(artist)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.textBody)
                            .lineLimit(1)
                    }
                    if !categoryColors.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(categoryColors.indices, id: \.self) { i in
                                Circle().fill(categoryColors[i]).frame(width: 7, height: 7)
                            }
                        }
                    }
                    if heartMode {
                        if info.isHearted {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.neonPink)
                        }
                    } else if info.rating > 0 {
                        HStack(spacing: 1) {
                            ForEach(0..<info.rating, id: \.self) { _ in
                                Image(systemName: "star.fill").font(.system(size: 8))
                            }
                        }
                        .foregroundStyle(Theme.star)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)

                // Format, Bitrate, Samplerate und Lautheit; unter 320 kbps orange markiert
                if info.quality != nil || info.lufs != nil {
                    HStack(spacing: 6) {
                        if let quality = info.quality {
                            let fake = info.fakeHint
                            HStack(spacing: 3) {
                                if quality.isLowBitrate || fake != nil {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                }
                                Text(fake.map { quality.label + " · " + $0 } ?? quality.label)
                            }
                            .foregroundStyle(fake != nil ? Theme.danger : quality.isLowBitrate ? Theme.neonOrange : Theme.textSecondary)
                        }
                        if let lufs = info.lufs {
                            Text(String(format: "%.1f LUFS", lufs).localizedDecimal)
                                .foregroundStyle(info.isPeakCritical ? Theme.danger : Theme.textSecondary)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                }

                if let note = info.note {
                    Text(note)
                        .font(.caption.italic())
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if let bpm = info.bpm {
                Text(String(format: "%.1f", bpm))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.textBody)
            }
            // Feste Spalte für die Tonart: BPM bleiben bündig, auch wenn ein Track keine Tonart hat
            ZStack(alignment: .trailing) {
                if let key = info.camelot {
                    CamelotBadge(key: key, compact: true)
                        .opacity(isCompatible || isCurrent ? 1 : 0.45)
                }
            }
            .frame(width: 44, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}
