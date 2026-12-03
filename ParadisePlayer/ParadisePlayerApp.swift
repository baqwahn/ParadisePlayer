import SwiftUI

@main
struct ParadisePlayerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
                #if os(macOS)
                .frame(minWidth: 900)
                #endif
        }
        #if os(macOS)
        // Startgröße: Player passt genau hinein, ohne leere Fläche darunter
        .defaultSize(width: 1120, height: 670)
        // Mindestgröße ergibt sich aus dem Inhalt: Player plus 1 cm Rand
        .windowResizability(.contentMinSize)
        #endif
        .commands {
            // ⌘Z macht die letzte Aktion der App rückgängig (Papierkorb, Wisch-Bewertung)
            CommandGroup(replacing: .undoRedo) {
                Button(tr("Rückgängig", "Undo")) { model.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canUndo)
            }
        }
    }
}
