import Foundation

/// Erreurs typées du moteur. Les messages (`errorDescription`) sont en français.
public enum RepairError: Error, Equatable, Sendable, LocalizedError {
    case permissionDenied(path: String)        // EACCES
    case operationNotPermitted(path: String)   // EPERM
    case readOnlyFileSystem(path: String)      // EROFS
    case adminCancelled
    case unsealedBundleRoot(path: String, entries: [String])
    case signingFailed(String)
    case commandFailed(command: String, status: Int32, message: String)
    case notFound(path: String)
    /// macOS (protection « Gestion des apps ») refuse la modification, même à root.
    case appManagementBlocked(path: String)
    /// Échec d'un outil externe : `summary` est affiché, `fullDetail` (stderr complet) est gardé à part.
    case toolFailure(summary: String, fullDetail: String)

    public static let appManagementMessage =
        "macOS bloque la modification de cette app (protection “Gestion des apps”). "
        + "Autorisez App Repair dans Réglages Système › Confidentialité et sécurité › Gestion des apps, puis réessayez."

    public var errorDescription: String? {
        switch self {
        case .permissionDenied(let p):
            return "Permission refusée sur « \(p) »."
        case .operationNotPermitted(let p):
            return "Opération non permise sur « \(p) » (protection système ou « Gestion des apps »)."
        case .readOnlyFileSystem(let p):
            return "« \(p) » se trouve sur un volume en lecture seule (image disque montée) : "
                + "traitez le .dmg d'origine ou copiez l'app avant de la réparer."
        case .adminCancelled:
            return "Authentification administrateur annulée."
        case .unsealedBundleRoot(_, let entries):
            let list = entries.isEmpty ? "(aucune entrée détectée)" : entries.map { "« \($0) »" }.joined(separator: ", ")
            return "Signature impossible : « unsealed contents present in the bundle root ». "
                + "Le bundle contient à sa racine des éléments autres que « Contents » : \(list). "
                + "Retirez-les (ou déplacez-les dans Contents/) puis relancez."
        case .signingFailed(let m):
            return "Signature échouée : \(m)"
        case .commandFailed(let c, let s, let m):
            return "Commande échouée (\(s)) : \(c)\(m.isEmpty ? "" : "\n\(m)")"
        case .notFound(let p):
            return "Élément introuvable : \(p)"
        case .appManagementBlocked:
            return Self.appManagementMessage
        case .toolFailure(let summary, _):
            return summary
        }
    }

    /// Traduit la sortie d'erreur d'un outil (xattr, codesign) en erreur typée, si reconnue.
    static func fromToolOutput(_ stderr: String, path: String) -> RepairError? {
        if stderr.contains("Read-only file system") { return .readOnlyFileSystem(path: path) }
        if stderr.contains("Operation not permitted") { return .operationNotPermitted(path: path) }
        if stderr.contains("Permission denied") { return .permissionDenied(path: path) }
        return nil
    }

    static func fromErrno(_ code: Int32, path: String) -> RepairError? {
        switch code {
        case EPERM: return .operationNotPermitted(path: path)
        case EACCES: return .permissionDenied(path: path)
        case EROFS: return .readOnlyFileSystem(path: path)
        default: return nil
        }
    }
}
