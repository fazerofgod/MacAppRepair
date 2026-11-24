import Foundation

public struct CleanReport: Sendable {
    /// Nombre de fichiers dont la quarantaine a été retirée.
    public var modified: Int
    /// Premières erreurs rencontrées, une par type (readOnly, notPermitted, permissionDenied).
    public var errors: [RepairError]
}

/// Retire UNIQUEMENT `com.apple.quarantine`, récursivement, sans suivre les liens symboliques.
public struct QuarantineCleaner: Sendable {
    public let maxParallelism: Int
    public let batchSize: Int

    public init(maxParallelism: Int = 8, batchSize: Int = 256) {
        self.maxParallelism = max(1, maxParallelism)
        self.batchSize = max(1, batchSize)
    }

    /// Retourne le nombre de fichiers modifiés ; lève la première erreur typée (après avoir traité tout le reste).
    @discardableResult
    public func clean(at url: URL) throws -> Int {
        let report = cleanReport(at: url)
        if let first = report.errors.first { throw first }
        return report.modified
    }

    public func cleanReport(at url: URL) -> CleanReport {
        let paths = Self.allPaths(under: url)
        let chunks = stride(from: 0, to: paths.count, by: batchSize).map { Array(paths[$0..<min($0 + batchSize, paths.count)]) }
        struct State { var next = 0; var modified = 0; var errors: [Int32: RepairError] = [:] }
        let state = LockedBox(State())
        let workers = min(maxParallelism, max(1, chunks.count))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                let index: Int? = state.withLock { s in
                    guard s.next < chunks.count else { return nil }
                    defer { s.next += 1 }
                    return s.next
                }
                guard let index else { return }
                var modified = 0
                var found: [Int32: RepairError] = [:]
                for path in chunks[index] {
                    switch XAttr.presence(path, XAttr.quarantine) {
                    case .absent: continue
                    case .failed(let e):
                        if let err = RepairError.fromErrno(e, path: path), found[e] == nil { found[e] = err }
                    case .present:
                        let e = XAttr.remove(path, XAttr.quarantine)
                        if e == 0 { modified += 1 }
                        else if e != ENOATTR, let err = RepairError.fromErrno(e, path: path), found[e] == nil { found[e] = err }
                    }
                }
                state.withLock { s in
                    s.modified += modified
                    for (k, v) in found where s.errors[k] == nil { s.errors[k] = v }
                }
            }
        }
        let final = state.withLock { $0 }
        let order: [Int32] = [EROFS, EPERM, EACCES]
        return CleanReport(modified: final.modified, errors: order.compactMap { final.errors[$0] })
    }

    /// Commande administrateur ciblée : ne touche que les fichiers qui portent réellement la quarantaine
    /// (`find -xattrname`), sans suivre les liens (`xattr -s`). Les chemins sont passés en arguments (quoting géré par `PrivilegedRunner`).
    static func privilegedCommand(for path: String) -> [String] {
        ["/usr/bin/find", path, "-xattrname", XAttr.quarantine,
         "-exec", "/usr/bin/xattr", "-s", "-d", XAttr.quarantine, "{}", "+"]
    }

    /// Vrai si au moins un élément de l'arborescence porte encore la quarantaine.
    public func hasQuarantine(at url: URL) -> Bool {
        for path in Self.allPaths(under: url) {
            if case .present = XAttr.presence(path, XAttr.quarantine) { return true }
        }
        return false
    }

    /// Racine + descendants, sans pré-chargement de propriétés.
    static func allPaths(under url: URL) -> [String] {
        let root = url.path
        var paths = [root]
        if let e = FileManager.default.enumerator(atPath: root) {
            for case let rel as String in e { paths.append(root + "/" + rel) }
        }
        return paths
    }
}
