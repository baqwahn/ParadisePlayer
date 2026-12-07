import SwiftUI

/// Gemeinsame Menüeinträge für einen Track: Rechtsklick/langes Drücken in der Liste,
/// „…“-Knopf in der Liste und „…“-Knopf im Player. So ist das Menü überall gleich.
struct TrackMenuItems: View {
    @Environment(AppModel.self) private var model
    let track: Track
    let onEdit: () -> Void

    var body: some View {
        let info = model.store.info(track.id)

        Button(action: onEdit) {
            Label(tr("Notiz und Tags", "Note and tags"), systemImage: "pencil")
        }

        // Bewerten
        if model.settings.ratingStyle == .heart {
            Button { model.toggleHeart(for: track) } label: {
                Label(info.isHearted ? tr("Herz entfernen", "Remove heart") : tr("Herz vergeben", "Add heart"),
                      systemImage: info.isHearted ? "heart.slash" : "heart")
            }
        } else {
            Menu {
                ForEach([5, 4, 3, 2, 1], id: \.self) { stars in
                    Button { model.setRating(stars, for: track) } label: {
                        Label(String(repeating: "★", count: stars), systemImage: info.rating == stars ? "checkmark" : "star")
                    }
                }
                Button { model.setRating(0, for: track) } label: {
                    Label(tr("Keine Bewertung", "No rating"), systemImage: info.rating == 0 ? "checkmark" : "star.slash")
                }
            } label: {
                Label(tr("Bewerten", "Rate"), systemImage: "star")
            }
        }

        // Echte Ordner im Musikordner: verschieben oder kopieren
        let current = model.folderPath(of: track)
        Menu {
            Button { model.moveTrack(track, toFolder: "") } label: {
                Label(tr("Hauptordner", "Main folder"), systemImage: current.isEmpty ? "checkmark" : "folder")
            }
            .disabled(current.isEmpty)
            ForEach(model.subfolders, id: \.self) { folder in
                Button { model.moveTrack(track, toFolder: folder) } label: {
                    Label(folder, systemImage: current == folder ? "checkmark" : "folder")
                }
                .disabled(current == folder)
            }
            Divider()
            Button {
                model.newFolderRequest = [track]
                model.newFolderCopies = false
                model.showNewFolderPrompt = true
            } label: {
                Label(tr("Neuer Ordner …", "New folder …"), systemImage: "folder.badge.plus")
            }
        } label: {
            Label(tr("In Ordner verschieben", "Move to folder"), systemImage: "folder")
        }
        Menu {
            Button { model.copyTracks([track], toFolder: "") } label: {
                Label(tr("Hauptordner", "Main folder"), systemImage: "folder")
            }
            .disabled(current.isEmpty)
            ForEach(model.subfolders, id: \.self) { folder in
                Button { model.copyTracks([track], toFolder: folder) } label: {
                    Label(folder, systemImage: "folder")
                }
                .disabled(current == folder)
            }
            Divider()
            Button {
                model.newFolderRequest = [track]
                model.newFolderCopies = true
                model.showNewFolderPrompt = true
            } label: {
                Label(tr("Neuer Ordner …", "New folder …"), systemImage: "folder.badge.plus")
            }
        } label: {
            Label(tr("In Ordner kopieren", "Copy to folder"), systemImage: "doc.on.doc")
        }

        // Kategorien
        if !model.settings.categories.isEmpty {
            Section(tr("Kategorien", "Categories")) {
                ForEach(model.settings.categories) { category in
                    let on = info.categories.contains(category.id)
                    Button { model.toggleCategory(category.id, for: track) } label: {
                        Label(category.name, systemImage: on ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
        }

        Divider()

        Button(role: .destructive) { model.trash(track) } label: {
            Label(tr("In den Papierkorb", "Move to trash"), systemImage: "trash")
        }
    }
}

/// Runder „…“-Knopf, der das Track-Menü öffnet.
struct TrackMenuButton<Items: View>: View {
    var size: CGFloat = 28
    @ViewBuilder let items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: size * 0.45, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.surfaceRaised))
                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(tr("Weitere Aktionen", "More actions"))
    }
}

/// Eingabefenster „Neuer Ordner“: legt den Ordner im Musikordner an und verschiebt den Track hinein.
struct NewFolderPrompt: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Nur anzeigen, wenn diese Ansicht gerade oben liegt (iPhone: Listenfenster vs. Hauptansicht).
    var isActive: Bool = true
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert(tr("Neuer Ordner", "New folder"), isPresented: Binding(
            get: { isActive && model.showNewFolderPrompt },
            set: { if !$0 { model.showNewFolderPrompt = false } }
        )) {
            TextField(tr("Name, z. B. Warm-up", "Name, e.g. Warm-up"), text: $name)
            Button(model.newFolderCopies ? tr("Anlegen und kopieren", "Create and copy") : tr("Anlegen und verschieben", "Create and move")) {
                model.createFolderAndMove(named: name, tracks: model.newFolderRequest)
                model.newFolderRequest = []
                name = ""
            }
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {
                model.newFolderCopies = false
                model.newFolderRequest = []
                name = ""
            }
        } message: {
            Text(tr("Der Ordner wird in deinem Musikordner angelegt.", "The folder is created inside your music folder."))
        }
    }
}

extension View {
    func newFolderPrompt(isActive: Bool = true) -> some View { modifier(NewFolderPrompt(isActive: isActive)) }
}
