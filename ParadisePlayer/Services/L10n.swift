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


/// Online-Anleitung und App-Version.
nonisolated enum AppInfo {
    /// Anleitung auf paradisehunter.de in der Sprache der App.
    static var guideURL: URL {
        URL(string: tr("https://paradisehunter.de/paradise-player-anleitung/",
                       "https://paradisehunter.de/paradise-player-guide/"))!
    }

    /// z. B. "1.0 (12)"
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }
}
