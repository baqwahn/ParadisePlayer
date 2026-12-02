import SwiftUI

/// Kategorien anlegen, umbenennen, Farbe wechseln, sortieren und löschen.
struct CategoriesView: View {
    @Environment(AppModel.self) private var model
    @State private var newName = ""
    @FocusState private var newNameFocused: Bool

    var body: some View {
        @Bindable var model = model
        List {
            if !model.settings.categories.isEmpty {
                Section {
                    ForEach($model.settings.categories) { $category in
                        HStack(spacing: 12) {
                            // Antippen wechselt die Farbe
                            Button {
                                category.colorIndex = (category.colorIndex + 1) % TrackCategory.colorCount
                            } label: {
                                Circle()
                                    .fill(category.color)
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr("Farbe wechseln", "Change color"))

                            TextField("Name", text: $category.name)

                            Text("\(model.trackCount(in: category.id))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { model.settings.categories[$0].id }
                        ids.forEach { model.deleteCategory($0) }
                    }
                    .onMove { from, to in
                        model.settings.categories.move(fromOffsets: from, toOffset: to)
                    }
                } footer: {
                    Text(tr("Namen antippen zum Umbenennen, Farbpunkt antippen zum Wechseln der Farbe, nach links wischen zum Löschen. Beim Löschen bleiben die Tracks erhalten, nur die Zuordnung entfällt.", "Tap a name to rename it, tap the color dot to change the color, swipe left to delete. Deleting keeps the tracks, only the assignment is removed."))
                }
            }

            Section {
                HStack(spacing: 10) {
                    TextField(tr("Neue Kategorie, z. B. Warm-up", "New category, e.g. Warm-up"), text: $newName)
                        .focused($newNameFocused)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button(tr("Hinzufügen", "Add"), action: add)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text(tr("Neu", "New"))
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(tr("Kategorien", "Categories"))
        .inlineTitle()
        .toolbar {
            #if os(iOS)
            if !model.settings.categories.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
            #endif
        }
    }

    private func add() {
        model.addCategory(named: newName)
        newName = ""
        newNameFocused = true
    }
}
