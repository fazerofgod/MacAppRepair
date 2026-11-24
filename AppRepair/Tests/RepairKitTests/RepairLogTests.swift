import Foundation
import Testing
@testable import RepairKit

struct RepairLogTests {
    @Test func rotatesAndKeepsThreeFiles() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let log = RepairLog(directory: dir.url, maxBytes: 200, fileCount: 3)
        for i in 0..<100 { log.log(.info, "ligne numéro \(i) avec du remplissage") }
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: dir.url.path))
        #expect(names == ["app.log", "app.log.1", "app.log.2"])
    }
}
