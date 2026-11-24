import Foundation

public struct Diagnoser: Sendable {
    public init() {}

    /// Diagnostic complet (avec vérification de signature ; `deep` = code imbriqué + toutes architectures).
    public func diagnose(_ url: URL, deepSignatureCheck: Bool = false, validateResources: Bool = true) async -> Diagnosis {
        await offload { Self.diagnoseSync(url, deepSignatureCheck: deepSignatureCheck, validateResources: validateResources) }
    }

    /// Diagnostic rapide : pas de vérification de signature (`signature == .unknown`, `isComplete == false`).
    public func quick(_ url: URL) -> Diagnosis {
        Self.build(url, checkSignature: false, deep: false, validateResources: true)
    }

    public static func diagnoseSync(_ url: URL, deepSignatureCheck: Bool, validateResources: Bool = true) -> Diagnosis {
        build(url, checkSignature: true, deep: deepSignatureCheck, validateResources: validateResources)
    }

    private static func build(_ url: URL, checkSignature: Bool, deep: Bool, validateResources: Bool) -> Diagnosis {
        let path = url.path
        let fm = FileManager.default
        var st = stat()
        guard lstat(path, &st) == 0 else {
            return Diagnosis(url: url, displayName: url.lastPathComponent, kind: .other, exists: false,
                             isQuarantined: false, isWritable: false, signature: .notApplicable)
        }
        let kind = ItemKind.classify(url)
        let name = kind == .appBundle ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent

        var quarantined = false
        var agent: String?
        var flags: UInt32?
        if let value = XAttr.read(path, XAttr.quarantine) {
            quarantined = true
            let text = String(decoding: value, as: UTF8.self)
            flags = QuarantinePolicy.parseFlags(text)
            let parts = text.split(separator: ";", omittingEmptySubsequences: false)
            if parts.count >= 3, !parts[2].isEmpty { agent = String(parts[2]) }
        }
        var froms: [String] = []
        if let data = XAttr.read(path, XAttr.whereFroms),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String] {
            froms = plist
        }
        let readOnly = (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
        var writable = fm.isWritableFile(atPath: path)
        let isBundle = kind == .appBundle || kind == .otherBundle
        if isBundle {
            var isDir: ObjCBool = false
            let contents = url.appendingPathComponent("Contents").path
            if fm.fileExists(atPath: contents, isDirectory: &isDir), isDir.boolValue {
                writable = writable && fm.isWritableFile(atPath: contents)
            }
        }
        var version: String?
        if kind == .appBundle,
           let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            version = plist["CFBundleShortVersionString"] as? String
        }

        let bundleID = isBundle ? Bundle(url: url)?.bundleIdentifier : nil

        let sig: SignatureStatus
        var complete = true
        if checkSignature {
            sig = kind.isCode ? SignatureChecker.check(url, deep: deep, validateResources: validateResources) : .notApplicable
        } else {
            sig = kind.isCode ? .unknown : .notApplicable
            complete = !kind.isCode
        }
        // Team ID : lecture de la signature seule (sans validation des ressources), peu coûteux.
        let team: String? = kind.isCode ? SignatureChecker.teamIdentifier(of: url) : nil
        var unsealed: [String] = []
        // Racine d'une .app : seul `Contents` est permis (sinon codesign échoue), signée ou non.
        if kind == .appBundle || sig.isUnsealedRoot {
            unsealed = ((try? fm.contentsOfDirectory(atPath: path)) ?? []).filter { $0 != "Contents" }.sorted()
        }
        return Diagnosis(url: url, displayName: name, kind: kind, exists: true, isQuarantined: quarantined,
                         quarantineAgent: agent, whereFroms: froms, isOnReadOnlyVolume: readOnly,
                         isWritable: writable, signature: sig, bundleVersion: version,
                         unsealedEntries: unsealed, isComplete: complete,
                         quarantineFlags: flags, teamIdentifier: team, bundleID: bundleID)
    }
}
