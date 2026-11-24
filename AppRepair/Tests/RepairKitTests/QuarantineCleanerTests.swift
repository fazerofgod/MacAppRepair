import Foundation
import Testing
@testable import RepairKit

struct QuarantineCleanerTests {
    @Test func removesOnlyQuarantineRecursively() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let root = dir.path("tree")
        let fm = FileManager.default
        var files: [String] = []
        for d in 0..<10 {
            let sub = root.appendingPathComponent("d\(d)/nested", isDirectory: true)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            for f in 0..<20 {
                let p = sub.appendingPathComponent("f\(f).txt")
                try "x".write(to: p, atomically: true, encoding: .utf8)
                files.append(p.path)
            }
        }
        #expect(files.count == 200)
        var quarantined = 0
        for (i, p) in files.enumerated() {
            setXattr(p, "com.example.keep", "yes")
            if i % 3 != 0 { setXattr(p, XAttr.quarantine, quarantineValue); quarantined += 1 }
        }
        setXattr(root.path, XAttr.quarantine, quarantineValue); quarantined += 1

        let cleaner = QuarantineCleaner(maxParallelism: 8, batchSize: 16)
        #expect(cleaner.hasQuarantine(at: root))
        let n = try cleaner.clean(at: root)
        #expect(n == quarantined)
        #expect(!cleaner.hasQuarantine(at: root))
        for p in files { #expect(hasXattr(p, "com.example.keep")) }
        #expect(try cleaner.clean(at: root) == 0)
    }
}
