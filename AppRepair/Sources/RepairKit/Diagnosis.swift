import Foundation

public enum PlannedAction: Sendable, Equatable, Hashable {
    case removeQuarantine
    case adHocSign

    public var label: String {
        switch self {
        case .removeQuarantine: return "Retirer la quarantaine"
        case .adHocSign: return "Signer (ad-hoc)"
        }
    }
}

public enum Problem: Sendable, Equatable {
    case readOnlyVolume
    case needsAdmin
    case unsealedBundleRoot([String])
    case notFound

    public var message: String {
        switch self {
        case .readOnlyVolume:
            return "Volume en lecture seule (image disque montée) : traitez le .dmg d'origine ou copiez l'app avant."
        case .needsAdmin:
            return "Droits administrateur nécessaires."
        case .unsealedBundleRoot(let e):
            return "Éléments parasites à la racine du bundle : " + (e.isEmpty ? "(inconnus)" : e.joined(separator: ", "))
        case .notFound:
            return "Élément introuvable."
        }
    }
}

/// Analyse de la quarantaine : flags (1er champ hex de `com.apple.quarantine`) et règle de décision.
public enum QuarantinePolicy {
    /// Bit « approuvé par l'utilisateur » (déjà ouvert / validé par Gatekeeper).
    public static let userApprovedBit: UInt32 = 0x40

    /// `0081;5f0b1c2d;Safari;UUID` → `0x81`. Nil si le champ est absent ou non hexadécimal.
    public static func parseFlags(_ value: String) -> UInt32? {
        let field = value.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let hex = field.trimmingCharacters(in: .whitespaces)
        guard !hex.isEmpty else { return nil }
        return UInt32(hex, radix: 16)
    }

    /// Quarantaine bénigne : approuvée (0x40) OU signature valide avec Team ID (Developer ID).
    /// Non signé, ad-hoc (pas de Team ID) ou signature invalide : jamais bénigne sauf approbation explicite.
    public static func isBenign(flags: UInt32?, signature: SignatureStatus, teamIdentifier: String?) -> Bool {
        if let flags, flags & userApprovedBit != 0 { return true }
        if signature == .valid, let t = teamIdentifier, !t.isEmpty { return true }
        return false
    }

    /// Faut-il planifier le retrait de la quarantaine ?
    public static func shouldRemove(isQuarantined: Bool, flags: UInt32?, signature: SignatureStatus,
                                    teamIdentifier: String?, force: Bool) -> Bool {
        guard isQuarantined else { return false }
        return force || !isBenign(flags: flags, signature: signature, teamIdentifier: teamIdentifier)
    }
}

public struct Diagnosis: Sendable, Equatable, Identifiable {
    public var id: URL { url }
    public var url: URL
    public var displayName: String
    public var kind: ItemKind
    public var exists: Bool
    public var isQuarantined: Bool
    /// Agent de quarantaine (3e champ de la valeur), ex. « Safari ».
    public var quarantineAgent: String?
    /// Flags de quarantaine (1er champ hexadécimal), ex. 0x81, 0xC1.
    public var quarantineFlags: UInt32?
    /// Team ID de la signature (Developer ID), nil si non signé / ad-hoc / non lu.
    public var teamIdentifier: String?
    public var whereFroms: [String]
    public var isOnReadOnlyVolume: Bool
    public var isWritable: Bool
    public var signature: SignatureStatus
    public var bundleVersion: String?
    /// `CFBundleIdentifier` (lecture seule), nil hors bundle.
    public var bundleID: String?
    /// Entrées à la racine d'un bundle autres que `Contents` (renseigné si « unsealed contents »).
    public var unsealedEntries: [String]
    /// Faux pour un diagnostic `quick` (signature non vérifiée, `.unknown`), vrai sinon.
    public var isComplete: Bool

    public init(
        url: URL, displayName: String, kind: ItemKind, exists: Bool = true, isQuarantined: Bool,
        quarantineAgent: String? = nil, whereFroms: [String] = [], isOnReadOnlyVolume: Bool = false,
        isWritable: Bool = true, signature: SignatureStatus, bundleVersion: String? = nil,
        unsealedEntries: [String] = [], isComplete: Bool = true,
        quarantineFlags: UInt32? = nil, teamIdentifier: String? = nil, bundleID: String? = nil
    ) {
        self.bundleID = bundleID
        self.quarantineFlags = quarantineFlags; self.teamIdentifier = teamIdentifier
        self.url = url; self.displayName = displayName; self.kind = kind; self.exists = exists
        self.isQuarantined = isQuarantined; self.quarantineAgent = quarantineAgent
        self.whereFroms = whereFroms; self.isOnReadOnlyVolume = isOnReadOnlyVolume
        self.isWritable = isWritable; self.signature = signature; self.bundleVersion = bundleVersion
        self.unsealedEntries = unsealedEntries; self.isComplete = isComplete
    }

    /// Bit 0x40 des flags de quarantaine : approuvée par l'utilisateur.
    public var isQuarantineUserApproved: Bool {
        guard let f = quarantineFlags else { return false }
        return f & QuarantinePolicy.userApprovedBit != 0
    }

    /// Quarantaine présente mais bénigne (approuvée, ou signature Developer ID valide).
    public var isQuarantineBenign: Bool {
        isQuarantined && QuarantinePolicy.isBenign(flags: quarantineFlags, signature: signature, teamIdentifier: teamIdentifier)
    }

    /// Actions prévues avec les options par défaut (quarantaine + signature si non signé/invalide).
    public var plannedActions: [PlannedAction] { plannedActions(for: RepairOptions()) }

    /// Règles : quarantaine présente non bénigne (ou `forceQuarantineRemoval`) → retrait ; code non signé/invalide → signature ad-hoc ;
    /// une signature valide n'est JAMAIS re-signée sauf `forceSign`.
    public func plannedActions(for options: RepairOptions) -> [PlannedAction] {
        guard exists else { return [] }
        var actions: [PlannedAction] = []
        if options.removeQuarantine,
           QuarantinePolicy.shouldRemove(isQuarantined: isQuarantined, flags: quarantineFlags, signature: signature,
                                         teamIdentifier: teamIdentifier, force: options.forceQuarantineRemoval) { actions.append(.removeQuarantine) }
        if kind.isCode {
            var needsSign = false
            switch signature {
            case .notSigned, .invalid: needsSign = options.signIfInvalid
            default: break
            }
            if options.forceSign { needsSign = true }
            if needsSign { actions.append(.adHocSign) }
        }
        return actions
    }

    /// Entrées parasites qui feront échouer la re-signature (nil si pas de signature prévue ou racine saine).
    func unsealedRootEntries(planned: [PlannedAction]) -> [String]? {
        guard planned.contains(.adHocSign), !unsealedEntries.isEmpty || signature.isUnsealedRoot else { return nil }
        return unsealedEntries
    }

    public var problem: Problem? {
        if !exists { return .notFound }
        let planned = plannedActions
        guard !planned.isEmpty else { return nil }
        if isOnReadOnlyVolume { return .readOnlyVolume }
        if let entries = unsealedRootEntries(planned: planned) { return .unsealedBundleRoot(entries) }
        if !isWritable { return .needsAdmin }
        return nil
    }
}
