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
                            .accessibilityLabel("Farbe wechseln")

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
                    Text("Namen antippen zum Umbenennen, Farbpunkt antippen zum Wechseln der Farbe, nach links wischen zum Löschen. Beim Löschen bleiben die Tracks erhalten, nur die Zuordnung entfällt.")
                }
            }

            Section {
                HStack(spacing: 10) {
                    TextField("Neue Kategorie, z. B. Warm-up", text: $newName)
                        .focused($newNameFocused)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button("Hinzufügen", action: add)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Neu")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Kategorien")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.settings.categories.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
        }
    }

    private func add() {
        model.addCategory(named: newName)
        newName = ""
        newNameFocused = true
    }
}
