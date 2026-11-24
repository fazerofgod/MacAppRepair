import Foundation

/// Erreurs typées de l'installation depuis une image disque. Messages en français.
public enum DMGInstallError: Error, Equatable, Sendable, LocalizedError {
    case dmgNotFound(path: String)
    case attachFailed(message: String)
    case noMountPoint
    case noAppInImage(name: String)
    case appRunning(name: String)
    case destinationUnavailable(path: String, message: String)
    case trashFailed(name: String, message: String)
    case copyFailed(name: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .dmgNotFound(let p):
            return "Image disque introuvable : \(p)"
        case .attachFailed(let m):
            return "Impossible de monter l'image disque" + (m.isEmpty ? "." : " : \(m)")
        case .noMountPoint:
            return "L'image disque a été montée mais aucun volume n'est lisible."
        case .noAppInImage(let n):
            return "Aucune app (.app) à la racine de l'image « \(n) » : rien à installer."
        case .appRunning(let n):
            return "« \(n) » est en cours d'exécution : quittez-la puis relancez l'installation."
        case .destinationUnavailable(let p, let m):
            return "Dossier de destination inutilisable « \(p) »" + (m.isEmpty ? "." : " : \(m)")
        case .trashFailed(let n, let m):
            return "Impossible de mettre l'ancienne version de « \(n) » à la Corbeille" + (m.isEmpty ? "." : " : \(m)")
        case .copyFailed(let n, let m):
            return "Copie de « \(n) » impossible" + (m.isEmpty ? "." : " : \(m)")
        }
    }

    /// Sortie d'outil complète, quand elle existe (pour le détail d'erreur).
    public var detail: String? {
        switch self {
        case .attachFailed(let m), .copyFailed(_, let m), .trashFailed(_, let m), .destinationUnavailable(_, let m):
            return m.isEmpty ? nil : m
        default: return nil
        }
    }
}

/// Installe les apps d'une image disque : monte (lecture seule), copie avec `ditto`, répare la copie, démonte.
///
/// Choix : si l'image contient plusieurs apps à la racine, **toutes** sont installées (les liens symboliques,
/// comme le raccourci « Applications », sont ignorés).
public struct DMGInstaller: Sendable {
    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String], _ input: String?) throws -> ProcessResult
    /// Met l'élément à la Corbeille et renvoie son nouvel emplacement (pour pouvoir le restaurer).
    public typealias Trasher = @Sendable (URL) throws -> URL?
    /// `(chemin de l'app existante à remplacer, bundle id)` → cette app précise tourne-t-elle ?
    public typealias RunningCheck = @Sendable (_ app: URL, _ bundleID: String?) -> Bool

    public struct Installation: Sendable, Equatable {
        public var app: URL
        /// Résultat de la réparation de la copie.
        public var repair: RepairResult
    }

    public struct Result: Sendable, Equatable {
        public var installations: [Installation]
        public var installedURLs: [URL] { installations.map(\.app) }
    }

    static let hdiutil = "/usr/bin/hdiutil"
    static let ditto = "/usr/bin/ditto"

    private let run: CommandRunner
    private let trash: Trasher
    private let isRunning: RunningCheck
    private let engine: RepairEngine
    private let log: RepairLog

    public static let defaultRun: CommandRunner = { try ProcessRunner.run($0, $1, input: $2) }
    public static let defaultTrash: Trasher = {
        var result: NSURL?
        try FileManager.default.trashItem(at: $0, resultingItemURL: &result)
        return result as URL?
    }

    public init(run: @escaping CommandRunner = DMGInstaller.defaultRun,
                trash: @escaping Trasher = DMGInstaller.defaultTrash,
                isRunning: @escaping RunningCheck = { _, _ in false },
                engine: RepairEngine = RepairEngine(), log: RepairLog = .shared) {
        self.run = run; self.trash = trash; self.isRunning = isRunning; self.engine = engine; self.log = log
    }

    /// /Applications si inscriptible, sinon ~/Applications (créé au besoin).
    public static func defaultDestination() -> URL {
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if FileManager.default.isWritableFile(atPath: system.path) { return system }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    }

    /// `options` : options de réparation (le mode simulation est ignoré : on installe pour de bon).
    /// `progress` : étapes lisibles (« Montage… », « Copie de X… »).
    public func install(dmg: URL, destination: URL? = nil, options: RepairOptions = RepairOptions(),
                        progress: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        let dest = destination ?? Self.defaultDestination()
        // `Task.isCancelled` n'est pas visible depuis la file GCD : on relaie l'annulation via un drapeau.
        let cancelled = LockedBox(false)
        let copies = try await withTaskCancellationHandler {
            try await offloadThrowing {
                try self.mountAndCopy(dmg: dmg, destination: dest, progress: progress,
                                      isCancelled: { cancelled.withLock { $0 } })
            }
        } onCancel: { cancelled.withLock { $0 = true } }
        try Task.checkCancellation()

        var opts = options
        opts.dryRun = false
        var installations: [Installation] = []
        for app in copies {
            progress?("Réparation de \(app.lastPathComponent)…")
            var repair = RepairResult(url: app, outcome: .failed("Réparation non exécutée"))
            for await event in engine.run([app], options: opts) {
                if case .finished(let r) = event { repair = r }
            }
            installations.append(Installation(app: app, repair: repair))
        }
        log.log(.info, "Installation de \(dmg.lastPathComponent) → \(copies.map(\.path).joined(separator: ", "))")
        return Result(installations: installations)
    }

    // MARK: - Montage + copie (synchrone, hors du pool coopératif)

    private func mountAndCopy(dmg: URL, destination: URL, progress: (@Sendable (String) -> Void)?,
                              isCancelled: @Sendable () -> Bool) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: dmg.path) else { throw DMGInstallError.dmgNotFound(path: dmg.path) }
        progress?("Montage de l'image disque…")
        let session = try attach(dmg)
        // Toujours démonter, même en cas d'erreur.
        MountRegistry.add(session.mounts)
        defer { detach(session); MountRegistry.remove(session.mounts) }
        guard !session.mounts.isEmpty else { throw DMGInstallError.noMountPoint }
        try checkCancelled(isCancelled)

        let apps = session.mounts.flatMap { Self.rootApps(in: $0) }
        guard !apps.isEmpty else { throw DMGInstallError.noAppInImage(name: dmg.lastPathComponent) }

        do { try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true) }
        catch { throw DMGInstallError.destinationUnavailable(path: destination.path, message: error.localizedDescription) }
        guard FileManager.default.isWritableFile(atPath: destination.path) else {
            throw DMGInstallError.destinationUnavailable(path: destination.path, message: "dossier non inscriptible")
        }

        // Vérification préalable pour tout le lot : on ne touche à rien si une app à remplacer tourne.
        let targets = apps.map { (source: $0, target: destination.appendingPathComponent($0.lastPathComponent)) }
        for t in targets where FileManager.default.fileExists(atPath: t.target.path) {
            let id = Bundle(url: t.target)?.bundleIdentifier ?? Bundle(url: t.source)?.bundleIdentifier
            if isRunning(t.target, id) { throw DMGInstallError.appRunning(name: t.target.deletingPathExtension().lastPathComponent) }
        }

        // Phase 1 : toutes les copies vers des dossiers temporaires du même volume que la destination.
        // Un échec ici ne remplace rien : l'existant reste intact.
        var staged: [(target: URL, copy: URL, tempDir: URL, name: String)] = []
        defer { for s in staged { try? FileManager.default.removeItem(at: s.tempDir) } }
        for t in targets {
            try checkCancelled(isCancelled)
            let name = t.target.deletingPathExtension().lastPathComponent
            progress?("Copie de \(name)…")
            let tempDir = try Self.makeTempDirectory(near: t.target)
            // Enregistré avant la copie : nettoyé même si elle échoue.
            let copy = tempDir.appendingPathComponent(t.target.lastPathComponent)
            staged.append((t.target, copy, tempDir, name))
            let r = try run(Self.ditto, [t.source.path, copy.path], nil)
            guard r.status == 0 else {
                throw DMGInstallError.copyFailed(name: name, message: r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        // Phase 2 : échanges (ancienne → Corbeille, nouvelle → en place), avec restauration si le déplacement échoue.
        var copies: [URL] = []
        for s in staged {
            try checkCancelled(isCancelled)
            progress?("Remplacement de \(s.name)…")
            var trashed: URL?
            if FileManager.default.fileExists(atPath: s.target.path) {
                do { trashed = try trash(s.target) }
                catch { throw DMGInstallError.trashFailed(name: s.name, message: error.localizedDescription) }
            }
            do { try FileManager.default.moveItem(at: s.copy, to: s.target) }
            catch {
                if let trashed {
                    do { try FileManager.default.moveItem(at: trashed, to: s.target) }
                    catch { log.log(.warning, "Restauration impossible de \(s.target.path) depuis \(trashed.path)") }
                }
                throw DMGInstallError.copyFailed(name: s.name, message: error.localizedDescription)
            }
            copies.append(s.target)
        }
        return copies
    }

    private func checkCancelled(_ isCancelled: @Sendable () -> Bool) throws {
        if isCancelled() { throw CancellationError() }
    }

    /// Dossier temporaire sur le même volume que `target` (sinon, dossier caché voisin).
    private static func makeTempDirectory(near target: URL) throws -> URL {
        if let u = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: target, create: true) { return u }
        let fallback = target.deletingLastPathComponent().appendingPathComponent(".apprepair-\(UUID().uuidString)", isDirectory: true)
        do { try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true) }
        catch { throw DMGInstallError.destinationUnavailable(path: target.deletingLastPathComponent().path, message: error.localizedDescription) }
        return fallback
    }

    /// Image montée : volumes et disques entiers (pour démonter même si aucun volume n'a pu être monté).
    private struct Session {
        var mounts: [URL]
        var devices: [String]
    }

    /// `hdiutil attach` (licence acceptée via stdin) → points de montage.
    private func attach(_ dmg: URL) throws -> Session {
        var r = try run(Self.hdiutil, ["attach", "-nobrowse", "-readonly", "-noautoopen", "-plist", dmg.path], "Y\n")
        // Code 35 (EAGAIN) : ressource momentanément occupée (ex. autre montage en cours) → quelques nouvelles tentatives.
        var attempts = 1
        while r.status == Int32(EAGAIN), attempts < 4 {
            Thread.sleep(forTimeInterval: 1)
            r = try run(Self.hdiutil, ["attach", "-nobrowse", "-readonly", "-noautoopen", "-plist", dmg.path], "Y\n")
            attempts += 1
        }
        guard r.status == 0 else {
            throw DMGInstallError.attachFailed(message: r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return Session(mounts: Self.mountPoints(fromPlistOutput: r.stdout), devices: Self.wholeDevices(fromPlistOutput: r.stdout))
    }

    private func detach(_ session: Session) {
        for m in session.mounts {
            let quiet = try? run(Self.hdiutil, ["detach", m.path, "-quiet"], nil)
            if quiet?.status != 0 {
                let forced = try? run(Self.hdiutil, ["detach", m.path, "-quiet", "-force"], nil)
                if forced?.status != 0 { log.log(.warning, "Démontage impossible : \(m.path)") }
            }
        }
        // Disques entiers restés attachés (ex. volume non monté) : démontage au mieux, l'échec est sans gravité
        // quand le démontage du volume les a déjà libérés.
        for dev in session.devices {
            if let r = try? run(Self.hdiutil, ["detach", dev, "-quiet"], nil), r.status != 0 {
                _ = try? run(Self.hdiutil, ["detach", dev, "-quiet", "-force"], nil)
            }
        }
    }

    // MARK: - Utilitaires purs

    /// `dev-entry` des disques entiers (`/dev/diskN`, sans suffixe de partition) du plist de `hdiutil attach`.
    static func wholeDevices(fromPlistOutput output: String) -> [String] {
        systemEntities(output).compactMap { $0["dev-entry"] as? String }
            .filter { $0.range(of: #"^/dev/disk\d+$"#, options: .regularExpression) != nil }
    }

    private static func systemEntities(_ output: String) -> [[String: Any]] {
        guard let start = output.range(of: "<?xml"), let end = output.range(of: "</plist>", options: .backwards) else { return [] }
        let xml = String(output[start.lowerBound..<end.upperBound])
        let plist = try? PropertyListSerialization.propertyList(from: Data(xml.utf8), options: [], format: nil) as? [String: Any]
        return plist?["system-entities"] as? [[String: Any]] ?? []
    }

    /// Extrait les `mount-point` du plist de `hdiutil attach`. Tolère du texte autour (licence affichée avant le plist).
    static func mountPoints(fromPlistOutput output: String) -> [URL] {
        systemEntities(output).compactMap { $0["mount-point"] as? String }.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Apps `.app` à la racine d'un volume : vrais répertoires, ni cachés, ni liens/alias. Si la racine n'en contient
    /// aucune, un seul niveau de sous-dossiers est exploré (hors liens).
    static func rootApps(in volume: URL) -> [URL] {
        let direct = realApps(in: volume)
        if !direct.isEmpty { return direct }
        return childDirectories(of: volume).flatMap { realApps(in: $0) }
            .sorted { $0.path < $1.path }
    }

    private static let appKeys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey]

    private static func entries(of dir: URL) -> [(url: URL, isDir: Bool)] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: appKeys, options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(appKeys)),
                  v.isSymbolicLink != true, v.isAliasFile != true else { return nil }
            return (u, v.isDirectory == true)
        }
    }

    private static func realApps(in dir: URL) -> [URL] {
        entries(of: dir).filter { $0.isDir && $0.url.pathExtension.lowercased() == "app" }
            .map(\.url).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func childDirectories(of dir: URL) -> [URL] {
        entries(of: dir).filter { $0.isDir && $0.url.pathExtension.lowercased() != "app" }.map(\.url)
    }
}

/// Registre thread-safe des volumes montés par l'installeur en cours (pour un démontage à la fermeture de l'app).
enum MountRegistry {
    private static let box = LockedBox([URL]())
    static func add(_ urls: [URL]) { box.withLock { $0.append(contentsOf: urls) } }
    static func remove(_ urls: [URL]) { box.withLock { $0.removeAll { u in urls.contains(u) } } }
    static var active: [URL] { box.withLock { $0 } }
}

extension DMGInstaller {
    /// Démontage au mieux des volumes encore montés par l'installeur (appelé à la fermeture de l'app).
    public static func detachActiveMounts() {
        for m in MountRegistry.active {
            if let r = try? defaultRun(hdiutil, ["detach", m.path, "-quiet"], nil), r.status == 0 { continue }
            _ = try? defaultRun(hdiutil, ["detach", m.path, "-quiet", "-force"], nil)
        }
    }
}
