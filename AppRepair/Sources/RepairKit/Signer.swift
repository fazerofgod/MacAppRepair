import Foundation

public struct Signer: Sendable {
    static let codesign = "/usr/bin/codesign"
    static let xattr = "/usr/bin/xattr"
    static let preserve = "--preserve-metadata=entitlements,requirements,flags,runtime"

    public init() {}

    /// `xattr -cr` (nettoie les « détritus » qui font échouer codesign) puis signature ad-hoc.
    /// Réessaie sans `--preserve-metadata` en cas d'échec non structurel
    /// (permissions / lecture seule / racine non scellée échouent à l'identique : pas de réessai inutile).
    public func sign(_ url: URL) throws {
        let path = url.path
        let clean = try ProcessRunner.run(Self.xattr, ["-cr", path])
        if clean.status != 0, let err = RepairError.fromToolOutput(clean.stderr, path: path) { throw err }

        var result = try ProcessRunner.run(Self.codesign, ["--force", "--deep", "--sign", "-", Self.preserve, path])
        if result.status != 0, Self.mapped(result.stderr, path: path) == nil {
            result = try ProcessRunner.run(Self.codesign, ["--force", "--deep", "--sign", "-", path])
        }
        if result.status != 0 { throw Self.mapped(result.stderr, path: path) ?? .toolFailure(summary: "Signature échouée : " + ErrorSummary.summarize(result.stderr),
                                                                                 fullDetail: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private static func mapped(_ stderr: String, path: String) -> RepairError? {
        if stderr.contains("unsealed contents present in the bundle root") {
            let entries = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
                .filter { $0 != "Contents" }.sorted()
            return .unsealedBundleRoot(path: path, entries: entries)
        }
        return RepairError.fromToolOutput(stderr, path: path)
    }

    /// Commandes équivalentes pour une exécution en administrateur (voir `PrivilegedRunner`).
    static func privilegedCommands(for path: String) -> [[String]] {
        let script = "\(codesign) --force --deep --sign - \(preserve) \"$1\" || \(codesign) --force --deep --sign - \"$1\""
        return [[xattr, "-cr", path], ["/bin/sh", "-c", script, "sh", path]]
    }
}
