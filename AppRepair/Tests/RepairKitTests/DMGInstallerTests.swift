import Foundation
import Testing
@testable import RepairKit

/// Vrai si hdiutil sait créer et monter une image dans cet environnement (sinon les tests DMG sont ignorés).
let hdiutilUsable: Bool = {
    guard FileManager.default.isExecutableFile(atPath: "/usr/bin/hdiutil"),
          let dir = try? TempDir() else { return false }
    defer { dir.remove() }
    let src = dir.path("src"); try? FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    try? "x".write(to: src.appendingPathComponent("f"), atomically: true, encoding: .utf8)
    let r = try? shell("/usr/bin/hdiutil", ["create", "-srcfolder", src.path, "-format", "UDZO", "-quiet", dir.path("t.dmg").path])
    return r?.status == 0
}()

/// Sérialisée : plusieurs `hdiutil attach` simultanés échouent parfois (EAGAIN).
@Suite(.serialized) struct DMGInstallerTests {
    static let log = RepairLog(directory: FileManager.default.temporaryDirectory.appendingPathComponent("apprepair-tests-log"))

    static func installer(trash: @escaping DMGInstaller.Trasher = DMGInstaller.defaultTrash,
                          running: Bool = false) -> DMGInstaller {
        DMGInstaller(trash: trash, isRunning: { _, _ in running },
                     engine: RepairEngine(log: log, elevator: { _ in Issue.record("élévation inattendue") }), log: log)
    }

    /// Crée un .dmg de test : Fake.app (script shell) + lien « Applications » (+ quarantaine sur le dmg et l'app).
    static func makeDMG(in dir: TempDir, volume: String, withApp: Bool = true, marker: String = "v1") throws -> URL {
        let src = dir.path("src-\(volume)")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        if withApp {
            let app = src.appendingPathComponent("Fake.app")
            let macOS = app.appendingPathComponent("Contents/MacOS")
            try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>CFBundleIdentifier</key><string>fr.apprepair.tests.fake</string>
            <key>CFBundleExecutable</key><string>Fake</string>
            <key>CFBundleName</key><string>Fake</string>
            <key>CFBundlePackageType</key><string>APPL</string>
            <key>CFBundleVersion</key><string>\(marker)</string>
            </dict></plist>
            """
            try plist.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
            let exe = macOS.appendingPathComponent("Fake")
            try "#!/bin/sh\nexit 0\n".write(to: exe, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
            setXattr(app.path, XAttr.quarantine, "0081;5f0b1c2d;Safari;")
        } else {
            try "rien".write(to: src.appendingPathComponent("LISEZMOI.txt"), atomically: true, encoding: .utf8)
        }
        try FileManager.default.createSymbolicLink(atPath: src.appendingPathComponent("Applications").path,
                                                   withDestinationPath: "/Applications")
        let dmg = dir.path("\(volume).dmg")
        let r = try shell("/usr/bin/hdiutil", ["create", "-srcfolder", src.path, "-volname", volume,
                                               "-format", "UDZO", "-quiet", dmg.path])
        guard r.status == 0 else { throw RepairError.commandFailed(command: "hdiutil create", status: r.status, message: r.stderr) }
        setXattr(dmg.path, XAttr.quarantine, "0081;5f0b1c2d;Safari;")
        return dmg
    }

    static func isMounted(_ volume: String) throws -> Bool {
        try shell("/usr/bin/hdiutil", ["info"]).stdout.contains("/Volumes/\(volume)")
    }

    static func volumeName() -> String { "AppRepairTest-" + UUID().uuidString.prefix(8) }

    @Test(.enabled(if: hdiutilUsable)) func installsRepairsAndDetaches() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let vol = Self.volumeName()
        let dmg = try Self.makeDMG(in: dir, volume: vol)
        let dest = dir.path("Apps")
        let steps = LockedBox([String]())
        let result = try await Self.installer().install(dmg: dmg, destination: dest) { s in steps.withLock { $0.append(s) } }

        let app = dest.appendingPathComponent("Fake.app")
        #expect(FileManager.default.fileExists(atPath: app.path))
        #expect(result.installedURLs.map(\.path) == [app.path])
        #expect(!hasXattr(app.path, XAttr.quarantine))
        guard case .repaired = result.installations.first?.repair.outcome else {
            Issue.record("attendu .repaired, obtenu \(String(describing: result.installations.first?.repair.outcome))"); return
        }
        #expect(!(try Self.isMounted(vol)))
        #expect(steps.withLock { $0 }.contains("Montage de l'image disque…"))
    }

    @Test(.enabled(if: hdiutilUsable)) func dmgWithoutAppFailsAndDetaches() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let vol = Self.volumeName()
        let dmg = try Self.makeDMG(in: dir, volume: vol, withApp: false)
        do {
            _ = try await Self.installer().install(dmg: dmg, destination: dir.path("Apps"))
            Issue.record("une erreur était attendue")
        } catch let e as DMGInstallError {
            #expect(e == .noAppInImage(name: dmg.lastPathComponent))
            #expect(e.errorDescription?.contains("Aucune app") == true)
        }
        #expect(!(try Self.isMounted(vol)))
        #expect(!FileManager.default.fileExists(atPath: dir.path("Apps/Fake.app").path))
    }

    @Test(.enabled(if: hdiutilUsable)) func existingAppIsTrashedAndReplaced() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let vol = Self.volumeName()
        let dmg = try Self.makeDMG(in: dir, volume: vol, marker: "nouvelle")
        let dest = dir.path("Apps")
        let old = dest.appendingPathComponent("Fake.app")
        try FileManager.default.createDirectory(at: old.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try "ancienne".write(to: old.appendingPathComponent("Contents/OLD"), atomically: true, encoding: .utf8)

        let fakeTrash = dir.path("Trash"); try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        let trashed = LockedBox([URL]())
        let installer = Self.installer(trash: { url in
            trashed.withLock { $0.append(url) }
            let dest = fakeTrash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        })
        _ = try await installer.install(dmg: dmg, destination: dest)

        #expect(trashed.withLock { $0 }.map(\.path) == [old.path])
        #expect(FileManager.default.fileExists(atPath: fakeTrash.appendingPathComponent("Fake.app/Contents/OLD").path))
        #expect(!FileManager.default.fileExists(atPath: old.appendingPathComponent("Contents/OLD").path))
        let info = try String(contentsOf: old.appendingPathComponent("Contents/Info.plist"), encoding: .utf8)
        #expect(info.contains("nouvelle"))
        #expect(!(try Self.isMounted(vol)))
    }

    @Test(.enabled(if: hdiutilUsable)) func runningAppIsRefusedWithoutChanges() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let vol = Self.volumeName()
        let dmg = try Self.makeDMG(in: dir, volume: vol)
        let dest = dir.path("Apps")
        let old = dest.appendingPathComponent("Fake.app")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let trashed = LockedBox(0)
        let installer = Self.installer(trash: { _ in trashed.withLock { $0 += 1 }; return nil }, running: true)
        do {
            _ = try await installer.install(dmg: dmg, destination: dest)
            Issue.record("une erreur était attendue")
        } catch let e as DMGInstallError {
            #expect(e == .appRunning(name: "Fake"))
        }
        #expect(trashed.withLock { $0 } == 0)
        #expect(FileManager.default.fileExists(atPath: old.path))
        #expect(!(try Self.isMounted(vol)))
    }

    @Test func missingDMGIsReported() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        do {
            _ = try await Self.installer().install(dmg: dir.path("nope.dmg"), destination: dir.path("Apps"))
            Issue.record("une erreur était attendue")
        } catch let e as DMGInstallError {
            #expect(e == .dmgNotFound(path: dir.path("nope.dmg").path))
        }
    }

    @Test func attachCommandUsesLicenseInputAndDetachRunsOnError() async throws {
        // Runner factice : enregistre les commandes, simule un attach avec licence avant le plist, sans app dans le volume.
        let dir = try TempDir(); defer { dir.remove() }
        let dmg = dir.path("x.dmg"); try "x".write(to: dmg, atomically: true, encoding: .utf8)
        let mount = dir.path("vol"); try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let calls = LockedBox([(String, [String], String?)]())
        let plist = """
        LICENCE…
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>system-entities</key><array>
        <dict><key>dev-entry</key><string>/dev/disk9</string></dict>
        <dict><key>mount-point</key><string>\(mount.path)</string></dict>
        </array></dict></plist>
        """
        let installer = DMGInstaller(run: { exe, args, input in
            calls.withLock { $0.append((exe, args, input)) }
            if args.first == "detach", !args.contains("-force") { return ProcessResult(status: 1, stdout: "", stderr: "busy") }
            return ProcessResult(status: 0, stdout: args.first == "attach" ? plist : "", stderr: "")
        }, log: Self.log)
        do { _ = try await installer.install(dmg: dmg, destination: dir.path("Apps")); Issue.record("erreur attendue") }
        catch let e as DMGInstallError { #expect(e == .noAppInImage(name: "x.dmg")) }
        let recorded = calls.withLock { $0 }
        #expect(recorded.first?.1 == ["attach", "-nobrowse", "-readonly", "-noautoopen", "-plist", dmg.path])
        #expect(recorded.first?.2 == "Y\n")
        #expect(recorded.contains { $0.1 == ["detach", mount.path, "-quiet"] })
        #expect(recorded.contains { $0.1 == ["detach", mount.path, "-quiet", "-force"] })
        #expect(recorded.contains { $0.1.first == "detach" && $0.1.contains("/dev/disk9") })
    }

    @Test func rootAppsIgnoreSymlinksAndHidden() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try FileManager.default.createDirectory(at: dir.path("B.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.path("A.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.path(".Hidden.app"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir.path("Link.app").path, withDestinationPath: "/Applications")
        #expect(DMGInstaller.rootApps(in: dir.url).map(\.lastPathComponent) == ["A.app", "B.app"])
    }

    @Test func rootAppsRejectFilesAndExploreOneLevel() throws {
        let dir = try TempDir(); defer { dir.remove() }
        // Un simple fichier nommé .app n'est pas une app ; aucune vraie app à la racine → un niveau de sous-dossiers.
        try "x".write(to: dir.path("Fichier.app"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: dir.path("Sub/Inner.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.path("Sub/Deep/Too.app"), withIntermediateDirectories: true)
        #expect(DMGInstaller.rootApps(in: dir.url).map(\.lastPathComponent) == ["Inner.app"])
    }

    @Test func failedCopyKeepsExistingAppAndTrashesNothing() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let dmg = dir.path("x.dmg"); try "x".write(to: dmg, atomically: true, encoding: .utf8)
        let mount = dir.path("vol")
        try FileManager.default.createDirectory(at: mount.appendingPathComponent("Fake.app"), withIntermediateDirectories: true)
        let dest = dir.path("Apps")
        let old = dest.appendingPathComponent("Fake.app")
        try FileManager.default.createDirectory(at: old.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try "ancienne".write(to: old.appendingPathComponent("Contents/OLD"), atomically: true, encoding: .utf8)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>system-entities</key><array>
        <dict><key>mount-point</key><string>\(mount.path)</string></dict>
        </array></dict></plist>
        """
        let trashed = LockedBox(0)
        let installer = DMGInstaller(run: { exe, args, _ in
            if exe == DMGInstaller.ditto { return ProcessResult(status: 1, stdout: "", stderr: "disque plein") }
            return ProcessResult(status: 0, stdout: args.first == "attach" ? plist : "", stderr: "")
        }, trash: { _ in trashed.withLock { $0 += 1 }; return nil }, log: Self.log)
        do { _ = try await installer.install(dmg: dmg, destination: dest); Issue.record("erreur attendue") }
        catch let e as DMGInstallError { #expect(e == .copyFailed(name: "Fake", message: "disque plein")) }
        #expect(trashed.withLock { $0 } == 0)
        #expect(FileManager.default.fileExists(atPath: old.appendingPathComponent("Contents/OLD").path))
        #expect(MountRegistry.active.isEmpty)
    }

    @Test func processRunnerFeedsStdin() throws {
        let r = try ProcessRunner.run("/bin/cat", [], input: "Y\n")
        #expect(r.status == 0 && r.stdout == "Y\n")
    }
}
