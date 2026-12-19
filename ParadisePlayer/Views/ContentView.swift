import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// iPad bzw. großes iPhone quer: Liste und Player gleichzeitig.
    private var isRegularWidth: Bool { horizontalSizeClass == .regular }
    /// iPhone quer.
    private var isCompactHeight: Bool { verticalSizeClass == .compact }
    #else
    // Mac: immer wie iPad, Anordnung nach Fensterform
    private var isRegularWidth: Bool { true }
    private var isCompactHeight: Bool { false }
    #endif

    @State private var showFolderPicker = false
    @State private var showSettings = false
    @State private var showEQ = false
    @State private var showList = false
    @State private var listDetent: PresentationDetent = .large
    /// Dateien werden gerade über das Fenster gezogen.
    @State private var dropTargeted = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                if model.folder.rootURL == nil {
                    onboarding
                } else if Platform.isMac {
                    macLayout
                } else if isRegularWidth {
                    GeometryReader { geo in
                        if geo.size.width > geo.size.height, model.settings.landscapeLayout == .stacked, geo.size.height < 600 {
                            // Große iPhones quer übereinander: zu wenig Höhe für Player und Liste,
                            // deshalb wie beim kleinen iPhone: Player scrollbar, Liste als Fenster
                            ScrollView {
                                VStack(spacing: 12) {
                                    PlayerView(showEQ: $showEQ)
                                    UpNextBar { showList = true }
                                        .padding(.horizontal, 12)
                                        .padding(.bottom, 8)
                                }
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        } else if geo.size.width > geo.size.height, model.settings.landscapeLayout == .sideBySide {
                            // iPad quer: Liste links, Player rechts
                            HStack(spacing: 0) {
                                TrackListView().frame(maxWidth: 440)
                                // Player immer komplett sichtbar, bei wenig Höhe verkleinert
                                FitToHeight { PlayerView(showEQ: $showEQ).padding(.bottom, 8) }
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            // iPad hochkant (oder quer übereinander): Player oben, Liste unten
                            VStack(spacing: 0) {
                                PlayerView(showEQ: $showEQ)
                                TrackListView()
                            }
                            .deferBottomSystemGestures()
                        }
                    }
                } else if isCompactHeight, model.settings.landscapeLayout == .sideBySide {
                    // iPhone quer: Liste links, Player rechts zum Scrollen (wie iPad quer)
                    GeometryReader { geo in
                        HStack(spacing: 0) {
                            TrackListView()
                                .frame(width: min(400, geo.size.width * 0.42))
                            Rectangle()
                                .fill(Theme.border)
                                .frame(width: 1)
                            // Auf dem iPhone nur mäßig verkleinern, der Rest wird scrollbar (Knöpfe bleiben gut treffbar)
                            FitToHeight(minScale: 0.75) { PlayerView(showEQ: $showEQ).padding(.bottom, 8) }
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .deferBottomSystemGestures()
                } else if isCompactHeight {
                    // iPhone quer übereinander: Player scrollbar, darunter die Leiste zur Liste
                    ScrollView {
                        VStack(spacing: 12) {
                            PlayerView(showEQ: $showEQ)
                            UpNextBar { showList = true }
                                .padding(.horizontal, 12)
                                .padding(.bottom, 8)
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .deferBottomSystemGestures()
                } else {
                    // iPhone hochkant: Player über den ganzen Bildschirm, Liste als eigenes Fenster
                    VStack(spacing: 12) {
                        // Füllt den Platz bis zur Leiste; ist er zu klein (z. B. Front-Bildschirm), wird der Player verkleinert
                        FitToHeight { PlayerView(showEQ: $showEQ) }
                        UpNextBar { showList = true }
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                    }
                    // Wischgesten am unteren Rand (Home, Einhandmodus) erst beim zweiten Wischen
                    .deferBottomSystemGestures()
                }
            }
            // Die Bildschirmtastatur (z. B. für die Suche) verändert das Layout nicht. Sonst hält die App
            // das iPad hochkant bei offener Tastatur für Querformat, baut alles um und schließt die Suche wieder.
            .ignoresSafeArea(.keyboard)
            // Dateien oder Ordner aus dem Finder ins Fenster ziehen
            .dropDestination(for: URL.self) { urls, _ in
                model.handleDrop(urls)
                return !urls.isEmpty
            } isTargeted: { dropTargeted = $0 }
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                        .strokeBorder(Theme.neonPink, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                        .background(
                            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                                .fill(Theme.neonPink.opacity(0.08))
                        )
                        .overlay {
                            Label(model.folder.rootURL == nil
                                  ? tr("Musikordner hier ablegen", "Drop music folder here")
                                  : tr("Hier ablegen: Ordner öffnen oder Tracks hinzufügen", "Drop here: open folder or add tracks"),
                                  systemImage: "square.and.arrow.down")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Capsule().fill(Theme.background.opacity(0.9)))
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .playerKeyCommands()
            #if os(macOS)
            // Mac: Titel und Ordner in der normalen Fenster-Titelzeile
            .navigationTitle("Paradise Player")
            .navigationSubtitle(model.folder.rootURL?.lastPathComponent ?? "")
            #endif
            .toolbar {
                ToolbarItem(placement: .barLeading) {
                    Button { showFolderPicker = true } label: { Image(systemName: "folder") }
                        .accessibilityLabel(tr("Ordner wählen", "Choose folder"))
                }
                #if os(iOS)
                ToolbarItem(placement: .principal) {
                    // Zwei Zeilen, wenn die Leiste hoch genug ist, sonst nur der Ordnername
                    ViewThatFits(in: .vertical) {
                        VStack(spacing: 0) {
                            Text("PARADISE PLAYER")
                                .font(.caption2.weight(.semibold))
                                .tracking(1.4)
                                .foregroundStyle(Theme.textSecondary)
                            Text(model.folder.rootURL?.lastPathComponent ?? "Paradise Player")
                                .font(Theme.title(17))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                        }
                        Text(model.folder.rootURL?.lastPathComponent ?? "Paradise Player")
                            .font(Theme.title(15))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                    }
                }
                #endif
                ToolbarItem(placement: .barTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel(tr("Einstellungen", "Settings"))
                }
            }
            .inlineTitle()
            // Beim Drehen ins Querformat ist die Liste schon sichtbar: Listenfenster schließen
            // Beim Drehen ins Querformat ist die Liste schon sichtbar: Listenfenster schließen
            .onChange(of: isCompactHeight) { _, compact in
                if compact, !isRegularWidth, model.settings.landscapeLayout == .sideBySide { showList = false }
            }
            .barBackground(Theme.background)
            // Hinweis mit "Rückgängig" nach Papierkorb oder Wisch-Bewertung
            .overlay(alignment: .bottom) {
                if let message = model.undoToast {
                    UndoToast(message: message, undo: { model.undo() }, close: { model.hideUndoToast() })
                        .padding(.horizontal, 16)
                        .padding(.bottom, 70)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.undoToast)
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { model.chooseFolder(url) }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .presentationBackground(Theme.background)
                    .macSheetSize(width: 560, height: 720)
            }
            .sheet(isPresented: $showList) {
                NavigationStack {
                    // Track antippen: Fenster schließt sich, der Player ist sofort zu sehen
                    TrackListView(onSelect: { showList = false }, useSystemSearch: true)
                        .searchable(text: Binding(get: { model.searchText }, set: { model.searchText = $0 }),
                                    prompt: tr("Titel, Interpret, Notiz", "Title, artist, note"))
                        .background(Theme.background)
                        .newFolderPrompt()
                        .navigationTitle(tr("Trackliste", "Track list"))
                        .inlineTitle()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(tr("Fertig", "Done")) { showList = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large], selection: $listDetent)
                .presentationBackground(Theme.background)
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
            }
            .sheet(isPresented: $showEQ) {
                EQView()
                    .presentationDetents([.height(340)])
                    .macSheetSize(width: 460, height: 340)
                    .presentationBackground(Theme.background)
            }
            .alert(tr("Hinweis", "Notice"), isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
            // Im Listenfenster (iPhone) zeigt das Fenster selbst die Ordner-Eingabe
            .newFolderPrompt(isActive: !showList)
            .task { await model.reloadIfNeeded() }
            // Abgleich mit anderen Geräten: jede Minute, beim Zurückkehren und beim Verlassen der App
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    model.savePosition()
                    await model.syncNow()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.savePosition() }
                if phase != .inactive { Task { await model.syncNow() } }
            }
            .onChange(of: model.engine.isPlaying) { _, playing in
                // Display bleibt beim Durchhören an
                Platform.keepScreenOn(playing)
            }
        }
        .tint(Theme.text)
    }

    /// Mac: Player in voller Höhe, darunter immer etwa 1 cm Luft. Das Fenster lässt sich
    /// nicht kleiner ziehen, als Player plus Rand brauchen (siehe windowResizability).
    @ViewBuilder
    private var macLayout: some View {
        if model.settings.landscapeLayout == .sideBySide {
            HStack(spacing: 0) {
                TrackListView()
                    .frame(minWidth: 340, idealWidth: 420, maxWidth: 440)
                VStack(spacing: 0) {
                    PlayerView(showEQ: $showEQ)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 40)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                PlayerView(showEQ: $showEQ)
                    .fixedSize(horizontal: false, vertical: true)
                TrackListView()
                    .frame(minHeight: 220)
            }
        }
    }

    private var onboarding: some View {
        VStack(spacing: 20) {
            Spacer()
            Text("THE RADIO")
                .font(.caption.weight(.semibold))
                .tracking(1.4)
                .foregroundStyle(Theme.textSecondary)
            Text("PARADISE PLAYER")
                .font(Theme.title(40))
                .tracking(-1.5)
                .foregroundStyle(Theme.text)
            Text(tr("Wähle den iCloud-Ordner mit deinen Tracks. Die App spielt direkt daraus und lädt Dateien nur bei Bedarf.", "Choose the iCloud folder with your tracks. The app plays directly from it and only downloads files when needed."))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textBody)
                .padding(.horizontal, 32)
            Button(tr("Ordner wählen", "Choose folder")) { showFolderPicker = true }
                .buttonStyle(PillButtonStyle(tint: Theme.text, foreground: Theme.background))
                .padding(.top, 8)
            Link(destination: AppInfo.guideURL) {
                Label(tr("Anleitung lesen", "Read the guide"), systemImage: "book")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.top, 4)
            Spacer()
            Rectangle()
                .fill(Theme.neonGradient)
                .frame(height: 3)
                .clipShape(Capsule())
                .padding(.horizontal, 60)
                .padding(.bottom, 40)
        }
    }
}

/// Leiste unter dem Player: öffnet die Trackliste und zeigt den nächsten Track.
struct UpNextBar: View {
    @Environment(AppModel.self) private var model
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.surfaceRaised))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("TRACKLISTE · \(model.visibleTracks.count)", "TRACK LIST · \(model.visibleTracks.count)"))
                        .font(.caption2.weight(.semibold))
                        .tracking(1)
                        .foregroundStyle(Theme.textSecondary)
                    Text(model.upcomingTrack.map { tr("Als Nächstes: ", "Up next: ") + model.title(for: $0) } ?? tr("Keine weiteren Tracks", "No more tracks"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.text)
    }
}

/// Kurzer Hinweis unten mit Rückgängig-Knopf, verschwindet nach 5 Sekunden.
struct UndoToast: View {
    let message: String
    let undo: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            Button(action: undo) {
                Text(tr("Rückgängig", "Undo"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.neonPink)
            }
            .buttonStyle(.plain)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Schließen", "Close"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(Color(hex: 0x1F1D22), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
        // Kompakt und mittig statt über die ganze Breite
        .frame(maxWidth: 440)
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
    }
}
