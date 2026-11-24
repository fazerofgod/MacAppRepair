import Foundation
import Testing
@testable import RepairKit

struct PreflightCheckTests {
    static let probeName = "local.apprepair.probe"

    /// .app factice (dossier + Contents) en quarantaine non approuvée.
    func fakeApp(_ dir: TempDir, quarantined: Bool = true) throws -> URL {
        let app = dir.path("Fake.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        if quarantined { setXattr(app.path, XAttr.quarantine, quarantineValue) }
        return app
    }

    func diagnosis(_ url: URL, signature: SignatureStatus = .valid, unsealed: [String] = []) -> Diagnosis {
        Diagnosis(url: url, displayName: "Fake", kind: .appBundle, isQuarantined: true, signature: signature,
                  unsealedEntries: unsealed, quarantineFlags: 0x81)
    }

    @Test func nothingToDo() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let app = try fakeApp(dir, quarantined: false)
        let d = Diagnosis(url: app, displayName: "Fake", kind: .appBundle, isQuarantined: false, signature: .valid)
        #expect(PreflightCheck().verdict(for: d, options: RepairOptions()) == .nothingToDo)
    }

    @Test func writableQuarantinedAppIsReady() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let app = try fakeApp(dir)
        let d = Diagnoser.diagnoseSync(app, deepSignatureCheck: false)
        #expect(PreflightCheck().verdict(for: d, options: RepairOptions()).isReady(with: .removeQuarantine))
    }

    /// Bout en bout : .app non signée avec un fichier parasite à la racine → bloquée avant la re-signature.
    @Test func unsignedAppWithStrayRootFileIsBlocked() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let app = try fakeApp(dir, quarantined: false)
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let bin = try makeUnsignedMachO(in: dir, name: "Fake")
        try FileManager.default.moveItem(at: bin, to: macOS.appendingPathComponent("Fake"))
        try """
        <?xml version="1.0"?><plist version="1.0"><dict>\
        <key>CFBundleExecutable</key><string>Fake</string>\
        <key>CFBundleIdentifier</key><string>local.fake</string></dict></plist>
        """.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: app.appendingPathComponent("parasite.txt").path, contents: Data())

        let d = Diagnoser.diagnoseSync(app, deepSignatureCheck: false)
        #expect(PreflightCheck().verdict(for: d, options: RepairOptions()) == .blocked(.unsealedRoot(["parasite.txt"])))

        try FileManager.default.removeItem(at: app.appendingPathComponent("parasite.txt"))
        let clean = Diagnoser.diagnoseSync(app, deepSignatureCheck: false)
        #expect(PreflightCheck().verdict(for: clean, options: RepairOptions()).isReady(with: .adHocSign))
    }

    @Test func epermProbeBlocksAppManagement() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let d = diagnosis(try fakeApp(dir))
        #expect(PreflightCheck(probe: { _ in EPERM }).verdict(for: d, options: RepairOptions()) == .blocked(.appManagement))
    }

    @Test func eaccesProbeNeedsPassword() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let d = diagnosis(try fakeApp(dir))
        #expect(PreflightCheck(probe: { _ in EACCES }).verdict(for: d, options: RepairOptions())
                == .needsPassword([.removeQuarantine]))
    }

    @Test func missingItemIsNotFound() {
        let url = URL(fileURLWithPath: "/tmp/apprepair-absent-\(UUID().uuidString).app")
        let d = Diagnoser.diagnoseSync(url, deepSignatureCheck: false)
        #expect(!d.exists)
        #expect(PreflightCheck().verdict(for: d, options: RepairOptions()) == .blocked(.notFound))
    }

    @Test func strayRootEntryBlocksResign() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let app = try fakeApp(dir)
        try "x".write(to: app.appendingPathComponent("stray.txt"), atomically: true, encoding: .utf8)
        let d = diagnosis(app, signature: .invalid("unsealed contents present in the bundle root (-1)"), unsealed: ["stray.txt"])
        #expect(PreflightCheck(probe: { _ in 0 }).verdict(for: d, options: RepairOptions(forceSign: true))
                == .blocked(.unsealedRoot(["stray.txt"])))
    }

    @Test func realProbeLeavesNoXattr() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let app = try fakeApp(dir)
        #expect(PreflightCheck.defaultProbe(app) == 0)
        #expect(!hasXattr(app.path, Self.probeName))
    }
}

private extension PreflightVerdict {
    func isReady(with action: PlannedAction) -> Bool {
        if case .ready(let a) = self { return a.contains(action) }
        return false
    }
}
