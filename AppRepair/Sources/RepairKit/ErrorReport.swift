import Foundation

/// Formateur unique du texte copié pour une ou plusieurs erreurs (réparation ou scan).
public enum ErrorReport {
    public struct Entry: Sendable, Equatable {
        public var name: String
        public var path: String
        public var message: String
        /// Sortie complète de l'outil externe, si disponible.
        public var detail: String?
        public init(name: String, path: String, message: String, detail: String? = nil) {
            self.name = name; self.path = path; self.message = message; self.detail = detail
        }
    }

    static let separator = "----------------------------------------"

    /// Texte prêt à copier ; chaîne vide si aucune erreur.
    public static func format(_ entries: [Entry], date: Date = Date()) -> String {
        guard !entries.isEmpty else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let header = "App Repair — rapport d'erreurs\nDate : \(f.string(from: date))\nErreurs : \(entries.count)"
        let sections = entries.map(section)
        return ([header] + sections).joined(separator: "\n\n\(separator)\n\n")
    }

    private static func section(_ e: Entry) -> String {
        var t = "Élément : \(e.name)\nChemin : \(e.path)\nMessage : \(e.message)"
        if let d = e.detail, !d.isEmpty { t += "\nDétail complet :\n\(d)" }
        return t
    }
}
