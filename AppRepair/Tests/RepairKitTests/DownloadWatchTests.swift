import Foundation
import Testing
@testable import RepairKit

struct DownloadWatchTests {
    typealias Entry = DownloadWatchPolicy.Entry
    typealias Stamp = DownloadWatchPolicy.Stamp
    let now = Date(timeIntervalSince1970: 1_000_000)

    func entry(_ name: String, size: Int64 = 10, age: TimeInterval = 60) -> Entry {
        Entry(name: name, stamp: Stamp(size: size, modified: now.addingTimeInterval(-age)))
    }

    @Test func eligibleNames() {
        #expect(DownloadWatchPolicy.isEligibleName("Foo.app"))
        #expect(DownloadWatchPolicy.isEligibleName("Foo.DMG"))
        #expect(DownloadWatchPolicy.isEligibleName("bar.pkg"))
        #expect(!DownloadWatchPolicy.isEligibleName("notes.txt"))
        #expect(!DownloadWatchPolicy.isEligibleName("archive.zip"))
        #expect(!DownloadWatchPolicy.isEligibleName(".hidden.dmg"))
        for ext in ["download", "crdownload", "part", "partial", "opdownload"] {
            #expect(!DownloadWatchPolicy.isEligibleName("Foo.dmg.\(ext)"))
        }
    }

    @Test func initialItemsAreNeverReported() {
        var d = NewItemDetector(initialNames: ["Old.dmg"])
        #expect(d.update(listing: [entry("Old.dmg")], now: now, isQuarantined: { _ in true }).isEmpty)
    }

    @Test func newOldEnoughQuarantinedItemIsReportedOnce() {
        var d = NewItemDetector(initialNames: [])
        let listing = [entry("New.dmg"), entry("note.txt"), entry("Foo.dmg.crdownload")]
        #expect(d.update(listing: listing, now: now, isQuarantined: { _ in true }) == ["New.dmg"])
        #expect(d.update(listing: listing, now: now.addingTimeInterval(5), isQuarantined: { _ in true }).isEmpty)
        #expect(!d.hasPending)
    }

    @Test func freshItemWaitsForStability() {
        var d = NewItemDetector(initialNames: [])
        let growing = entry("New.pkg", size: 100, age: 0.1)
        #expect(d.update(listing: [growing], now: now, isQuarantined: { _ in true }).isEmpty)
        #expect(d.hasPending)
        // La taille change : toujours en cours.
        let bigger = entry("New.pkg", size: 200, age: 0.1)
        #expect(d.update(listing: [bigger], now: now.addingTimeInterval(0.5), isQuarantined: { _ in true }).isEmpty)
        // Empreinte inchangée au passage suivant : stable.
        #expect(d.update(listing: [bigger], now: now.addingTimeInterval(1), isQuarantined: { _ in true }) == ["New.pkg"])
        #expect(!d.hasPending)
    }

    @Test func itemWithoutQuarantineIsRetriedThenIgnored() {
        var d = NewItemDetector(initialNames: [], quarantineAttempts: 3)
        let listing = [entry("Local.app")]
        #expect(d.update(listing: listing, now: now, isQuarantined: { _ in false }).isEmpty)
        #expect(d.hasPending)
        #expect(d.update(listing: listing, now: now, isQuarantined: { _ in false }).isEmpty)
        #expect(d.update(listing: listing, now: now, isQuarantined: { _ in false }).isEmpty)
        #expect(!d.hasPending)
        #expect(d.update(listing: listing, now: now, isQuarantined: { _ in true }).isEmpty)
    }

    @Test func quarantineAppearingLateIsStillReported() {
        var d = NewItemDetector(initialNames: [])
        let listing = [entry("Late.dmg")]
        #expect(d.update(listing: listing, now: now, isQuarantined: { _ in false }).isEmpty)
        #expect(d.update(listing: listing, now: now, isQuarantined: { _ in true }) == ["Late.dmg"])
        #expect(!d.hasPending)
    }

    @Test func partialDownloadRenamedBecomesNew() {
        var d = NewItemDetector(initialNames: [])
        #expect(d.update(listing: [entry("X.dmg.download")], now: now, isQuarantined: { _ in true }).isEmpty)
        #expect(d.update(listing: [entry("X.dmg")], now: now, isQuarantined: { _ in true }) == ["X.dmg"])
    }

    @Test func removedThenRedownloadedIsReportedAgain() {
        var d = NewItemDetector(initialNames: [])
        #expect(d.update(listing: [entry("A.dmg")], now: now, isQuarantined: { _ in true }) == ["A.dmg"])
        #expect(d.update(listing: [], now: now, isQuarantined: { _ in true }).isEmpty)
        #expect(d.update(listing: [entry("A.dmg")], now: now, isQuarantined: { _ in true }) == ["A.dmg"])
    }

    @Test func listingSkipsHiddenAndReadsStamps() throws {
        let dir = try TempDir(); defer { dir.remove() }
        try "abc".write(to: dir.path("a.dmg"), atomically: true, encoding: .utf8)
        try "x".write(to: dir.path(".b.dmg"), atomically: true, encoding: .utf8)
        let l = DownloadWatchPolicy.listing(of: dir.url)
        #expect(l.map(\.name) == ["a.dmg"])
        #expect(l.first?.stamp.size == 3)
        setXattr(dir.path("a.dmg").path, XAttr.quarantine, quarantineValue)
        #expect(DownloadWatchPolicy.isQuarantined(dir.path("a.dmg")))
        #expect(!DownloadWatchPolicy.isQuarantined(dir.path(".b.dmg")))
    }
}
