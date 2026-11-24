import Foundation
import Testing
@testable import RepairKit

struct EngineTests {
    static let log = RepairLog(directory: FileManager.default.temporaryDirectory.appendingPathComponent("apprepair-tests-log"))
    static func engine() -> RepairEngine {
        RepairEngine(log: log, elevator: { _ in Issue.record("élévation inattendue") })
    }

    static func collect(_ urls: [URL], _ options: RepairOptions = RepairOptions()) async -> (results: [URL: RepairOutcome], summary: RepairSummary?) {
        var results: [URL: RepairOutcome] = [:]
        var summary: RepairSummary?
        for await e in engine().run(urls, options: options) {
            if case .finished(let r) = e { results[r.url] = r.outcome }
            if case .allDone(let s) = e { summary = s }
        }
        return (results, summary)
    }

    func quarantinedFile(_ dir: TempDir, _ name: String) throws -> URL {
        let f = dir.path(name)
        try "data".write(to: f, atomically: true, encoding: .utf8)
        setXattr(f.path, XAttr.quarantine, quarantineValue)
        return f
    }

    @Test func dryRunChangesNothing() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let f = try quarantinedFile(dir, "a.txt")
        let (res, summary) = await Self.collect([f], RepairOptions(dryRun: true))
        #expect(res[f] == .wouldDo([.removeQuarantine]))
        #expect(hasXattr(f.path, XAttr.quarantine))
        #expect(summary?.wouldDo == 1)
    }

    @Test func realRunRepairsQuarantine() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let f = try quarantinedFile(dir, "a.txt")
        setXattr(f.path, "com.example.keep", "1")
        let (res, summary) = await Self.collect([f])
        #expect(res[f] == .repaired([.removedQuarantine(files: 1)]))
        #expect(!hasXattr(f.path, XAttr.quarantine))
        #expect(hasXattr(f.path, "com.example.keep"))
        #expect(summary?.repaired == 1 && summary?.failed == 0)
    }

    @Test func cleanFileIsAlreadyOK() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let f = dir.path("ok.txt"); try "x".write(to: f, atomically: true, encoding: .utf8)
        let (res, _) = await Self.collect([f])
        #expect(res[f] == .alreadyOK)
    }

    @Test func missingFileFails() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let f = dir.path("nope")
        let (res, summary) = await Self.collect([f])
        guard case .failed = res[f] else { Issue.record("attendu .failed, obtenu \(String(describing: res[f]))"); return }
        #expect(summary?.failed == 1 && summary?.repaired == 0)
    }

    @Test func unsignedMachOGetsSignedThenValid() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let bin = try makeUnsignedMachO(in: dir)
        setXattr(bin.path, XAttr.quarantine, quarantineValue)
        let before = await Diagnoser().diagnose(bin, deepSignatureCheck: false)
        #expect(before.kind == .machO)
        #expect(before.signature == .notSigned)
        #expect(before.plannedActions == [.removeQuarantine, .adHocSign])

        let (res, _) = await Self.collect([bin])
        #expect(res[bin] == .repaired([.removedQuarantine(files: 1), .signedAdHoc]))
        let after = await Diagnoser().diagnose(bin, deepSignatureCheck: true)
        #expect(after.signature == .valid)
        #expect(!after.isQuarantined)
        // Une signature valide n'est pas re-signée.
        #expect(after.plannedActions.isEmpty)
        let (again, _) = await Self.collect([bin])
        #expect(again[bin] == .alreadyOK)
    }

    @Test func diagnosisParsesQuarantineAgent() async throws {
        let dir = try TempDir(); defer { dir.remove() }
        let f = try quarantinedFile(dir, "a.txt")
        let d = await Diagnoser().diagnose(f, deepSignatureCheck: false)
        #expect(d.isQuarantined && d.quarantineAgent == "Safari")
        #expect(d.signature == .notApplicable)
        #expect(d.isWritable && !d.isOnReadOnlyVolume)
    }
}
