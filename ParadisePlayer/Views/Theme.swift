import SwiftUI

/// Design-System, angelehnt an paradisehunter.de:
/// fast schwarzer Hintergrund, cremeweiße Schrift, DM Sans für Titel,
/// Karten mit feiner Linie und 20 pt Radius, Pill-Buttons,
/// Neonverlauf aus dem Logo (Orange, Pink, Violett) als Akzent.
enum Theme {
    // MARK: Farben (je nach gewähltem Farbschema)
    nonisolated private static var c: ThemeColors { ThemeState.shared.theme.colors }

    nonisolated static var background: Color { c.background }
    nonisolated static var surface: Color { c.surface }
    /// Knöpfe und angehobene Flächen
    nonisolated static var surfaceRaised: Color { c.surfaceRaised }
    nonisolated static var border: Color { c.border }

    nonisolated static var text: Color { c.text }
    nonisolated static var textBody: Color { c.text.opacity(0.76) }
    nonisolated static var textSecondary: Color { c.text.opacity(0.5) }

    /// Zweiter Akzent (im Standard Neon-Orange)
    nonisolated static var neonOrange: Color { c.accent2 }
    /// Hauptakzent (im Standard Neon-Pink): Abspielkopf, Auswahl, Hervorhebungen
    nonisolated static var neonPink: Color { c.accent }
    static let violet = Color(hex: 0x7646DD)
    static let cyan = Color(hex: 0x2096C9)
    /// Wellenform-Bänder (warmer Neon-Verlauf wie im Logo)
    static let waveBass = Color(hex: 0xC2185B)   // Tiefrot/Magenta
    static let waveMid = Color(hex: 0xFF7A1A)    // Orange
    static let waveHigh = Color(hex: 0xFFD23F)   // Gelb
    /// Farbe für den LUFS-Verlauf in der Wellenform.
    static let loudness = Color(hex: 0x4FD1F5)
    static let danger = Color(hex: 0xD91842)
    /// Schalter (Toggles): etwas gedämpfter Akzent, gut erkennbar auf dunklem Grund.
    nonisolated static var toggleTint: Color { c.toggle }
    nonisolated static var buttonIcon: Color { c.buttonIcon }
    nonisolated static var playFill: Color { c.playFill }
    nonisolated static var playIcon: Color { c.playIcon }
    static let star = Color(hex: 0xFFC23D)

    /// Verlauf aus dem Logo, für Wellenform und Akzente.
    nonisolated static var neonGradient: LinearGradient {
        LinearGradient(colors: [neonOrange, neonPink, violet], startPoint: .leading, endPoint: .trailing)
    }

    // MARK: Maße
    static let radiusCard: CGFloat = 20
    static let radiusField: CGFloat = 12
    static let spacing: CGFloat = 16

    // MARK: Schrift
    /// DM Sans, falls im Projekt eingebunden (siehe README), sonst Systemschrift.
    static func title(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        let candidates = weight == .regular
            ? ["DMSans-Regular", "DMSans-Regular_Medium", "DM Sans"]
            : ["DMSans-Medium", "DMSans-Regular_Medium", "DMSans-Regular", "DM Sans"]
        for name in candidates where Platform.fontExists(name, size: size) {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: weight)
    }
}

/// Aktuelles Farbschema. Beobachtbar, damit sich alle Ansichten beim Wechsel sofort neu zeichnen.
@Observable
nonisolated final class ThemeState: @unchecked Sendable {
    static let shared = ThemeState()
    var theme: PlayerTheme = .paradise
}

/// Die Farben eines Schemas.
nonisolated struct ThemeColors: Sendable {
    var background: Color
    /// Karten (Player, Trackliste)
    var surface: Color
    /// Knöpfe und angehobene Flächen
    var surfaceRaised: Color
    var border: Color
    var text: Color
    /// Symbole auf den runden Knöpfen
    var buttonIcon: Color
    /// Großer Play-Knopf und andere gefüllte Knöpfe
    var playFill: Color
    var playIcon: Color
    var accent: Color
    var accent2: Color
    var toggle: Color
}

extension PlayerTheme {
    /// Passende Wellenform-Farben, werden beim Wechsel des Schemas vorgeschlagen.
    nonisolated var suggestedPalette: WaveformPalette {
        switch self {
        case .paradise: .sunset
        case .oled: .mono
        case .midnight: .deepSea
        case .studio: .classic
        case .violet: .neonNight
        case .redAnthracite: .sunset
        }
    }

    nonisolated var colors: ThemeColors {
        switch self {
        case .paradise:
            // Original: halbtransparente Flächen in Creme
            ThemeColors(
                background: Color(hex: 0x111013),
                surface: Color(hex: 0xF2EFE4, opacity: 0.05),
                surfaceRaised: Color(hex: 0xF2EFE4, opacity: 0.09),
                border: Color(hex: 0xF2EFE4, opacity: 0.14),
                text: Color(hex: 0xF2EFE4),
                buttonIcon: Color(hex: 0xF2EFE4),
                playFill: Color(hex: 0xF2EFE4),
                playIcon: Color(hex: 0x111013),
                accent: Color(hex: 0xF0287A),
                accent2: Color(hex: 0xFF7A1A),
                toggle: Color(hex: 0xD6367A)
            )
        case .oled:
            Self.solid(background: 0x000000, surface: 0x0C0C0E, raised: 0x1C1C1F, border: 0x2C2C30,
                       text: 0xFFFFFF, icon: 0xFFFFFF, playFill: 0x3A3A3D, playIcon: 0xFFFFFF,
                       accent: 0xFF375F, accent2: 0xFF9F0A, toggle: 0xE0335A)
        case .midnight:
            Self.solid(background: 0x0A1120, surface: 0x111B2E, raised: 0x1B2A44, border: 0x2A3D5E,
                       text: 0xE6EEF8, icon: 0x9FDCF5, playFill: 0x4FD1F5, playIcon: 0x0A1120,
                       accent: 0x4FD1F5, accent2: 0x7AA2FF, toggle: 0x2E9CC4)
        case .studio:
            // Warmes Dunkelbraun, Knöpfe mit orangem Rand und orangen Symbolen
            Self.solid(background: 0x1A0F07, surface: 0x1E1C1A, raised: 0x342418, border: 0x6A3A14,
                       text: 0xF5EDE4, icon: 0xFFA347, playFill: 0xFF8A1F, playIcon: 0x1A0F07,
                       accent: 0xFF8A1F, accent2: 0xFFC23D, toggle: 0xE07A1A)
        case .violet:
            Self.solid(background: 0x110A19, surface: 0x1D1229, raised: 0x2D1D40, border: 0x432C5C,
                       text: 0xF1EAF7, icon: 0xDCC4FF, playFill: 0xB36BFF, playIcon: 0x110A19,
                       accent: 0xB36BFF, accent2: 0xF0287A, toggle: 0x9152D9)
        case .redAnthracite:
            // Bordeaux-Hintergrund, Karten in dunklem Weinrot, Knöpfe in Anthrazit, Play-Knopf rot
            Self.solid(background: 0x3D0A12, surface: 0x2A1418, raised: 0x3A3D43, border: 0x5A3A40,
                       text: 0xF3ECE6, icon: 0xF3ECE6, playFill: 0xD7263D, playIcon: 0xFFFFFF,
                       accent: 0xFF5A5F, accent2: 0xFF9A5C, toggle: 0xD7263D)
        }
    }

    /// Schema mit deckenden Flächen.
    nonisolated private static func solid(background: UInt32, surface: UInt32, raised: UInt32, border: UInt32,
                                          text: UInt32, icon: UInt32, playFill: UInt32, playIcon: UInt32,
                                          accent: UInt32, accent2: UInt32, toggle: UInt32) -> ThemeColors {
        ThemeColors(
            background: Color(hex: background),
            surface: Color(hex: surface),
            surfaceRaised: Color(hex: raised),
            border: Color(hex: border),
            text: Color(hex: text),
            buttonIcon: Color(hex: icon),
            playFill: Color(hex: playFill),
            playIcon: Color(hex: playIcon),
            accent: Color(hex: accent),
            accent2: Color(hex: accent2),
            toggle: Color(hex: toggle)
        )
    }
}

extension Color {
    nonisolated init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// Karte wie auf der Website: leicht abgesetzte Fläche, feine Linie, großer Radius.
struct CardStyle: ViewModifier {
    var padding: CGFloat = Theme.spacing
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
    }
}

extension View {
    func card(padding: CGFloat = Theme.spacing) -> some View { modifier(CardStyle(padding: padding)) }
}

/// Runder Icon-Button im Stil der Website-Buttons.
struct CircleIconButtonStyle: ButtonStyle {
    var size: CGFloat = 48
    var filled = false
    /// Füllfarbe im gefüllten Zustand (Standard: Creme)
    var fillColor: Color = Theme.playFill
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(filled ? Theme.playIcon : Theme.buttonIcon)
            .frame(width: size, height: size)
            .background(Circle().fill(filled ? fillColor : Theme.surfaceRaised))
            .overlay(Circle().strokeBorder(filled ? .clear : Theme.border, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Pill-Button wie "Contact" auf der Website.
struct PillButtonStyle: ButtonStyle {
    var tint: Color = Theme.surfaceRaised
    var foreground: Color = Theme.text
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(Capsule().fill(tint))
            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

nonisolated enum TimeFormat {
    static func string(_ t: TimeInterval) -> String {
        guard t.isFinite, t >= 0 else { return "0:00" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension WaveformPalette {
    var bass: Color { Color(hex: hex.bass) }
    var mid: Color { Color(hex: hex.mid) }
    var high: Color { Color(hex: hex.high) }
    var curve: Color { Color(hex: hex.curve) }
}

extension TrackCategory {
    /// Acht gut unterscheidbare Farben für Kategorien.
    static let palette: [Color] = [
        Color(hex: 0xF0287A), // Pink
        Color(hex: 0xFF7A1A), // Orange
        Color(hex: 0xFFD23F), // Gelb
        Color(hex: 0x5ED39A), // Grün
        Color(hex: 0x4FD1F5), // Hellblau
        Color(hex: 0x4C7DFF), // Blau
        Color(hex: 0x9B6BFF), // Violett
        Color(hex: 0xFF6B6B), // Koralle
    ]

    var color: Color { Self.palette[((colorIndex % Self.palette.count) + Self.palette.count) % Self.palette.count] }
}
