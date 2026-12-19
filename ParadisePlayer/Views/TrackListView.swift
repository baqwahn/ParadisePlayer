import SwiftUI

struct TrackListView: View {
    @Environment(AppModel.self) private var model
    /// Wird nach dem Antippen eines Tracks aufgerufen (iPhone: Listenfenster schließen, Player zeigen).
    var onSelect: (() -> Void)? = nil
    /// iPhone-Listenfenster: Suchfeld vom System (erscheint beim Herunterziehen der Liste).
    var useSystemSearch = false
    @FocusState private var searchFocused: Bool
    @State private var editingTrack: Track?
    /// Track unter dem Mauszeiger (Mac/iPad): zeigt den „…“-Knopf.
    @State private var hoveredID: String?
    /// Track wurde direkt in der Liste angeklickt: Liste dann nicht verschieben.
    @State private var selectedInList: String?
    /// iPhone quer: wenig Breite, Filter dann als Symbole statt Wörter.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if !useSystemSearch { searchField }

            HStack(spacing: 10) {
                Picker("Filter", selection: $model.filter) {
                    ForEach(TrackFilter.cases(for: model.settings.ratingStyle)) { filter in
                        let label = filter.label(for: model.settings.ratingStyle)
                        if verticalSizeClass == .compact, let symbol = filter.symbol(for: model.settings.ratingStyle) {
                            Image(systemName: symbol)
                                .accessibilityLabel(Text(label))
                                .tag(filter)
                        } else {
                            Text(label).tag(filter)
                        }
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

                // Ordner: Filter und „Alle angezeigten verschieben/kopieren nach …“ (eigene Ansicht, siehe unten)
                if model.folder.rootURL != nil { FolderMenuButton() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            // Fortschritt der iCloud-Downloads
            if model.downloadTotal > 0, !model.downloadIDs.isEmpty {
                let done = model.downloadTotal - model.downloadIDs.count
                HStack(spacing: 8) {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    ProgressView(value: Double(done), total: Double(model.downloadTotal))
                        .tint(Theme.cyan)
                    Text("iCloud \(done)/\(model.downloadTotal)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize()
                    Button { model.stopDownloads() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Downloads nicht weiter verfolgen", "Stop tracking downloads"))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }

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
                // Filter, Kategorie, Ordner oder Suche geändert: zum laufenden (bzw. zuletzt gehörten) Track springen
                .onChange(of: filterSignature) { _, _ in
                    scrollToCurrent(proxy, animated: false)
                }
                // Nach dem Start: zur Stelle, an der du aufgehört hast
                .task(id: model.tracks.count) {
                    guard model.currentID == nil, model.lastPlayedID != nil else { return }
                    try? await Task.sleep(for: .milliseconds(150))
                    scrollToCurrent(proxy, animated: false)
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

    /// Ändert sich, sobald sich Filter, Kategorie, Ordner oder Suche ändern.
    private var filterSignature: String {
        "\(model.filter.rawValue)|\(model.categoryFilter)|\(model.folderFilter ?? "*")|\(model.searchText)"
    }

    /// Rollt zum laufenden Track, sonst zum zuletzt gehörten (falls er in der Liste steht).
    private func scrollToCurrent(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let id = model.currentID ?? model.lastPlayedID,
              model.visibleTracks.contains(where: { $0.id == id }) else { return }
        Task {
            // Kurz warten, bis die Liste nach dem Filtern neu aufgebaut ist
            try? await Task.sleep(for: .milliseconds(60))
            if animated { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            else { proxy.scrollTo(id, anchor: .center) }
        }
    }

    /// Suchfeld über der Liste (Mac, iPad, iPhone quer). ⌘F springt hinein, Esc leert es.
    private var searchField: some View {
        let text = Binding(get: { model.searchText }, set: { model.searchText = $0 })
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.textSecondary)
            TextField(tr("Suchen: Titel, Interpret, Notiz", "Search: title, artist, note"), text: text)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .submitLabel(.search)
                .onKeyPress(.escape) {
                    model.searchText = ""
                    searchFocused = false
                    return .handled
                }
            if !model.searchText.isEmpty {
                Button { model.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Suche löschen", "Clear search"))
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(Theme.surfaceRaised))
        .overlay(Capsule().strokeBorder(searchFocused ? Theme.neonPink.opacity(0.7) : Theme.border, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 10)
        // ⌘F: ins Suchfeld springen (unsichtbarer Knopf nur für das Tastenkürzel)
        .background(
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        )
    }

    private func row(_ track: Track) -> some View {
        let isCurrent = track.id == model.currentID
        let hovered = hoveredID == track.id
        return ZStack(alignment: .topTrailing) {
            TrackRow(
                title: model.title(for: track),
                artist: model.artist(for: track),
                info: model.store.info(track.id),
                isCurrent: isCurrent,
                isLastPlayed: !isCurrent && track.id == model.lastPlayedID,
                isCompatible: model.isCompatibleWithCurrent(track),
                isDownloaded: track.isDownloaded,
                heartMode: model.settings.ratingStyle == .heart,
                categoryColors: model.categories(of: track).map(\.color),
                reservesMenuSpace: Platform.showsHoverControls
            )
            .contentShape(Rectangle())
            // Mac/iPad: Track als Datei herausziehen (Finder, Rekordbox, Browser-Upload)
            .trackDrag(track, title: model.title(for: track))
            // Klick gleichzeitig mit dem Ziehen erkennen, damit sich beide nicht blockieren
            .simultaneousGesture(TapGesture().onEnded {
                selectedInList = track.id
                model.select(track)
                onSelect?()
            })

            // „…“-Knopf oben rechts, erscheint beim Überfahren mit der Maus (Mac/iPad).
            // Der Titel lässt dafür rechts Platz. Auf dem iPhone: langes Drücken.
            if Platform.showsHoverControls {
                TrackMenuButton(size: 26) {
                    TrackMenuItems(track: track) { editingTrack = track }
                }
                .padding(.top, 2)
                .opacity(hovered ? 1 : 0)
                .allowsHitTesting(hovered)
                .animation(.easeOut(duration: 0.12), value: hovered)
            }
        }
        // Nur beim Hineinfahren umschalten: Verlässt die Maus die Zeile, weil sie ins geöffnete Menü wandert,
        // bleibt der „…“-Knopf stehen (sonst verschwindet sein Menü-Anker und die Anzeige flackert)
        .onHover { inside in
            if inside, hoveredID != track.id { hoveredID = track.id }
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
                .fill(isCurrent ? Theme.surfaceRaised
                      : (track.id == model.lastPlayedID ? Theme.neonPink.opacity(0.10) : Color.clear))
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
    /// Zuletzt gehörter Track (nach Neustart oder wenn gerade nichts läuft): „hier aufgehört“.
    var isLastPlayed = false
    let isCompatible: Bool
    let isDownloaded: Bool
    var heartMode = false
    var categoryColors: [Color] = []
    /// Rechts neben dem Titel Platz für den „…“-Knopf lassen (Mac/iPad).
    var reservesMenuSpace = false

    /// Aufbau: Titel über die ganze Breite, darunter Interpret,
    /// unten Format/LUFS links und Herz, BPM, Tonart rechts in festen Spalten.
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if isCurrent {
                    Image(systemName: "waveform").foregroundStyle(Theme.neonPink)
                } else if isLastPlayed {
                    Image(systemName: "bookmark.fill").foregroundStyle(Theme.neonPink)
                        .accessibilityLabel(tr("Zuletzt gehört", "Last played"))
                } else if !isDownloaded {
                    Image(systemName: "icloud").foregroundStyle(Theme.textSecondary)
                } else {
                    Color.clear
                }
            }
            .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 3) {
                // 1. Titel über die volle Breite
                Text(title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, reservesMenuSpace ? 34 : 0)

                // 2. Interpret, Kategorien, Sterne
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
                    if !heartMode, info.rating > 0 {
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

                // 3. Links Format/LUFS, rechts Herz, BPM, Tonart
                HStack(alignment: .center, spacing: 8) {
                    qualityLine
                    Spacer(minLength: 6)
                    rightColumns
                }

                // 4. Notiz
                if let note = info.note {
                    Text(note)
                        .font(.caption.italic())
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Format, Bitrate, Samplerate und Lautheit; unter 320 kbps orange, Verdacht auf Fake rot.
    @ViewBuilder
    private var qualityLine: some View {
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
        .layoutPriority(-1)
    }

    /// Herz, BPM und Tonart in festen Spalten, damit sie in allen Zeilen untereinander stehen.
    private var rightColumns: some View {
        // Am rechten Rand: Herz – BPM – Tonart, jeweils 8 pt Abstand.
        // Die Tonart-Badges sind alle gleich breit, dadurch stehen BPM untereinander.
        HStack(spacing: 8) {
            if heartMode, info.isHearted {
                Image(systemName: "heart.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.neonPink)
            }
            if let bpm = info.bpm {
                Text(String(format: "%.1f", bpm))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.textBody)
            }
            ZStack {
                if let key = info.camelot {
                    CamelotBadge(key: key, compact: true)
                        .opacity(isCompatible || isCurrent ? 1 : 0.45)
                }
            }
            .frame(width: 40)
        }
        .fixedSize()
    }
}

/// Ordner-Menü über der Liste: Filter nach Ordner und Sammel-Aktionen für alle angezeigten Tracks.
///
/// Eigene Ansicht, die nur von den Ordnern und dem Ordner-Filter abhängt. So wird das Menü nicht
/// bei jedem Fortschritt der Hintergrund-Analyse neu aufgebaut (sonst klappen Untermenüs zu).
/// Welche Tracks betroffen sind, wird erst beim Klick ermittelt.
struct FolderMenuButton: View {
    @Environment(AppModel.self) private var model
    /// Offenes Auswahlfenster: nil = keins, true = kopieren, false = verschieben
    @State private var bulkCopy: Bool?

    var body: some View {
        Menu {
            if !model.subfolders.isEmpty {
                Picker(tr("Anzeigen", "Show"), selection: Binding(
                    get: { model.folderFilter },
                    set: { model.folderFilter = $0 }
                )) {
                    Text(tr("Alle Ordner", "All folders")).tag(String?.none)
                    Text(tr("Nur Hauptordner", "Main folder only")).tag(String?.some(""))
                    ForEach(model.subfolders, id: \.self) { folder in
                        Text(folder).tag(String?.some(folder))
                    }
                }
            }

            // Ohne Untermenüs: Die würden bei jeder Aktualisierung der Liste wieder zuklappen.
            Section(tr("Alle angezeigten Tracks", "All shown tracks")) {
                Button { bulkCopy = false } label: {
                    Label(tr("Verschieben nach …", "Move to …"), systemImage: "arrow.right.doc.on.clipboard")
                }
                Button { bulkCopy = true } label: {
                    Label(tr("Kopieren nach …", "Copy to …"), systemImage: "doc.on.doc")
                }
                Button { model.downloadTracks(model.visibleTracks) } label: {
                    Label(tr("Aus iCloud laden", "Download from iCloud"), systemImage: "icloud.and.arrow.down")
                }
                Button { model.evictTracks(model.visibleTracks) } label: {
                    Label(tr("Downloads entfernen", "Remove downloads"), systemImage: "icloud.and.arrow.up")
                }
            }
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
        // Auswahlfenster mit den Zielordnern (bleibt stehen, auch wenn die Liste dahinter neu zeichnet)
        .confirmationDialog(
            bulkCopy == true
                ? tr("Alle angezeigten Tracks kopieren nach", "Copy all shown tracks to")
                : tr("Alle angezeigten Tracks verschieben nach", "Move all shown tracks to"),
            isPresented: Binding(get: { bulkCopy != nil }, set: { if !$0 { bulkCopy = nil } }),
            titleVisibility: .visible
        ) {
            let copy = bulkCopy ?? false
            Button(tr("Hauptordner", "Main folder")) { run(copy: copy, to: "") }
            ForEach(model.subfolders, id: \.self) { folder in
                Button(folder) { run(copy: copy, to: folder) }
            }
            Button(tr("Neuer Ordner …", "New folder …")) {
                model.newFolderRequest = model.visibleTracks
                model.newFolderCopies = copy
                model.showNewFolderPrompt = true
            }
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
        } message: {
            Text(bulkCopy == true
                 ? tr("Die Originale bleiben, wo sie sind.", "The originals stay where they are.")
                 : tr("Lässt sich rückgängig machen.", "Can be undone."))
        }
    }

    /// Ermittelt die angezeigten Tracks erst jetzt, beim Klick.
    private func run(copy: Bool, to folder: String) {
        let shown = model.visibleTracks
        guard !shown.isEmpty else { return }
        if copy { model.copyTracks(shown, toFolder: folder) } else { model.moveTracks(shown, toFolder: folder) }
    }
}
