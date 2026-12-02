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
