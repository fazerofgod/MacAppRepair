import Foundation

/// Cause qui empêchera la réparation d'un élément (constatée sans rien modifier).
public enum Blocker: Sendable, Equatable {
    case appManagement
    case readOnlyVolume
    case unsealedRoot([String])
    case notFound

    public var message: String {
        switch self {
        case .appManagement:
            return "macOS protège cette app (Gestion des apps). Autorisez App Repair dans Réglages Système › Confidentialité et sécurité › Gestion des apps."
        case .readOnlyVolume:
            return "Volume en lecture seule (image disque montée)."
        case .unsealedRoot(let entries):
            return "Bundle altéré : éléments parasites à la racine" + (entries.isEmpty ? "." : " (\(entries.joined(separator: ", "))).")
        case .notFound:
            return "Élément introuvable."
        }
    }
}

public enum PreflightVerdict: Sendable, Equatable {
    case nothingToDo
    case ready([PlannedAction])
    case needsPassword([PlannedAction])
    case blocked(Blocker)

    public var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }
}

/// Prévisualisation non destructive : dit ce qui va se passer et ce qui bloquera.
public struct PreflightCheck: Sendable {
    static let probeAttribute = "local.apprepair.probe"

    /// Renvoie 0 ou un errno.
    public typealias Probe = @Sendable (URL) -> Int32
    private let probe: Probe

    public init(probe: @escaping Probe = PreflightCheck.defaultProbe) { self.probe = probe }

    /// Pose puis retire un xattr jetable sur la racine (même contrôle que la vraie réparation, « Gestion des apps » inclus).
    /// Le retrait est toujours tenté si la pose a réussi.
    public static func defaultProbe(_ url: URL) -> Int32 {
        let path = url.path
        let byte: [UInt8] = [1]
        guard setxattr(path, probeAttribute, byte, byte.count, 0, XATTR_NOFOLLOW) == 0 else { return errno }
        _ = XAttr.remove(path, probeAttribute)
        return 0
    }

    public func verdict(for d: Diagnosis, options: RepairOptions) -> PreflightVerdict {
        // `plannedActions` est vide pour un élément absent : notFound doit passer avant « rien à faire ».
        if !d.exists { return .blocked(.notFound) }
        let actions = d.plannedActions(for: options)
        if actions.isEmpty { return .nothingToDo }
        if d.isOnReadOnlyVolume { return .blocked(.readOnlyVolume) }
        if let entries = d.unsealedRootEntries(planned: actions) { return .blocked(.unsealedRoot(entries)) }
        if d.kind == .appBundle {
            switch probe(d.url) {
            case EPERM: return .blocked(.appManagement)
            case EACCES: return .needsPassword(actions)
            default: break
            }
        }
        return d.isWritable ? .ready(actions) : .needsPassword(actions)
    }
}
