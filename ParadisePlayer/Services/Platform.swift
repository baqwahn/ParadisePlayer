import SwiftUI
#if os(iOS)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

/// Unterschiede zwischen iPhone/iPad und Mac an einer Stelle.
/// Auf dem Mac werden iPhone-Eigenheiten (Vibration, Tastatur-Typen, Leistenstile) einfach weggelassen.

enum Haptics {
    static func impact() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }
}

enum Platform {
    nonisolated static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Tastaturkürzel-Hilfe zeigen: Mac und iPad (dort oft mit Tastatur).
    static var showsKeyboardHelp: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }

    /// Knöpfe, die beim Überfahren mit Maus oder Trackpad erscheinen: Mac und iPad.
    static var showsHoverControls: Bool { showsKeyboardHelp }

    /// Bildschirm bleibt an, solange Musik läuft (nur iPhone/iPad).
    static func keepScreenOn(_ on: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }

    static func fontExists(_ name: String, size: CGFloat) -> Bool {
        #if os(iOS)
        UIFont(name: name, size: size) != nil
        #else
        NSFont(name: name, size: size) != nil
        #endif
    }
}

extension ToolbarItemPlacement {
    /// Links in der Leiste (iPhone) bzw. Navigationsbereich (Mac).
    static var barLeading: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    /// Rechts in der Leiste (iPhone) bzw. Hauptaktion (Mac).
    static var barTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }
}

extension View {
    /// Kleiner Titel in der Leiste (nur iPhone/iPad).
    @ViewBuilder
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Wischgesten am unteren Rand (Home-Balken) erst beim zweiten Wischen.
    @ViewBuilder
    func deferBottomSystemGestures() -> some View {
        #if os(iOS)
        defersSystemGestures(on: .bottom)
        #else
        self
        #endif
    }

    /// Hintergrund der Titelleiste.
    @ViewBuilder
    func barBackground(_ color: Color) -> some View {
        #if os(iOS)
        toolbarBackground(color, for: .navigationBar)
        #else
        self
        #endif
    }

    /// Großschreibung am Wortanfang (Interpreten-Feld).
    @ViewBuilder
    func capitalizeWords() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.words)
        #else
        self
        #endif
    }

    /// Zahlentastatur mit Komma (BPM-Feld).
    @ViewBuilder
    func decimalKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }

    /// Fenster auf dem Mac in sinnvoller Größe (Sheets haben dort sonst Minimalgröße).
    @ViewBuilder
    func macSheetSize(width: CGFloat = 520, height: CGFloat = 640) -> some View {
        #if os(macOS)
        frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #else
        self
        #endif
    }
}
