import Foundation
import Security

public enum SignatureStatus: Sendable, Equatable, Hashable {
    case valid
    case notSigned
    case invalid(String)
    case notApplicable
    case unknown

    public var label: String {
        switch self {
        case .valid: return "Valide"
        case .notSigned: return "Non signé"
        case .invalid: return "Invalide"
        case .notApplicable: return "N/A"
        case .unknown: return "?"
        }
    }

    var isUnsealedRoot: Bool {
        if case .invalid(let m) = self { return m.contains("unsealed contents present in the bundle root") }
        return false
    }
}

/// Vérification native via Security.framework.
public enum SignatureChecker {
    /// `deep` ajoute la vérification du code imbriqué et de toutes les architectures (lent sur les gros bundles).
    /// `validateResources == false` ajoute `kSecCSDoNotValidateResources` : beaucoup plus rapide (pas de hash de
    /// toutes les ressources) mais ne détecte pas les ressources modifiées.
    public static func check(_ url: URL, deep: Bool, validateResources: Bool = true) -> SignatureStatus {
        var code: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(rawValue: 0), &code)
        guard created == errSecSuccess, let code else {
            return created == errSecCSUnsigned ? .notSigned : .invalid(message(for: created))
        }
        var raw = UInt32(kSecCSStrictValidate)
        if !validateResources { raw |= UInt32(kSecCSDoNotValidateResources) }
        if deep { raw |= UInt32(kSecCSCheckNestedCode) | UInt32(kSecCSCheckAllArchitectures) }
        var cfError: Unmanaged<CFError>?
        let status = SecStaticCodeCheckValidityWithErrors(code, SecCSFlags(rawValue: raw), nil, &cfError)
        let detail = cfError.map { CFErrorCopyDescription($0.takeRetainedValue()) as String? } ?? nil
        switch status {
        case errSecSuccess: return .valid
        case errSecCSUnsigned: return .notSigned
        default: return .invalid(message(for: status, detail: detail))
        }
    }

    /// Team ID (Developer ID) lu dans les informations de signature ; nil si non signé ou ad-hoc.
    public static func teamIdentifier(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(rawValue: 0), &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: UInt32(kSecCSSigningInformation)), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private static func message(for status: OSStatus, detail: String? = nil) -> String {
        if status == errSecCSUnsealedAppRoot {
            return "unsealed contents present in the bundle root (\(status))"
        }
        let base = (SecCopyErrorMessageString(status, nil) as String?) ?? "erreur de signature"
        if let detail, !detail.isEmpty, !base.contains(detail) { return "\(base) (\(status)) — \(detail)" }
        return "\(base) (\(status))"
    }
}
