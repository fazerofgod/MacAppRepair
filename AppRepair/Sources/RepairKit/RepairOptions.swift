import Foundation

public struct RepairOptions: Sendable, Equatable {
    public var removeQuarantine: Bool = true
    public var signIfInvalid: Bool = true
    public var forceSign: Bool = false
    public var dryRun: Bool = false
    public var maxConcurrency: Int = 4
    /// Valide aussi le sceau des ressources (lent sur les grosses apps : plusieurs secondes).
    /// Par défaut, seuls l'exécutable et la structure de signature sont vérifiés.
    public var fullSignatureCheck: Bool = false

    /// Retire la quarantaine même si elle est bénigne (approuvée, ou app signée Developer ID valide).
    public var forceQuarantineRemoval: Bool = false

    public init(removeQuarantine: Bool = true, signIfInvalid: Bool = true, forceSign: Bool = false,
                dryRun: Bool = false, maxConcurrency: Int = 4, fullSignatureCheck: Bool = false,
                forceQuarantineRemoval: Bool = false) {
        self.removeQuarantine = removeQuarantine; self.signIfInvalid = signIfInvalid
        self.forceSign = forceSign; self.dryRun = dryRun; self.maxConcurrency = maxConcurrency
        self.fullSignatureCheck = fullSignatureCheck
        self.forceQuarantineRemoval = forceQuarantineRemoval
    }
}
