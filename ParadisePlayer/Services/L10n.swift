import Foundation

/// Zweisprachige Oberfläche: Deutsch und Englisch.
///
/// Die Sprache folgt der Geräte-Einstellung bzw. der App-Sprache unter
/// Einstellungen > Apps > Paradise Player > Sprache. Deutsch → deutsche Texte,
/// alle anderen Sprachen → Englisch.
nonisolated enum L10n {
    static let isGerman: Bool = (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("de")

    /// Für Zahlenformate (Dezimalkomma im Deutschen).
    static let locale = Locale(identifier: isGerman ? "de_DE" : "en_US")
}

/// Text in der App-Sprache: `tr("Deutsch", "English")`.
nonisolated func tr(_ german: String, _ english: String) -> String {
    L10n.isGerman ? german : english
}

extension String {
    /// "-13.2" → "-13,2" im Deutschen, im Englischen unverändert.
    nonisolated var localizedDecimal: String {
        L10n.isGerman ? replacingOccurrences(of: ".", with: ",") : self
    }
}
