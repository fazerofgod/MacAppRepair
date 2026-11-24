import Foundation
import Testing
@testable import RepairKit

struct ItemKindTests {
    @Test func classification() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let text = dir.path("note.txt"); try "hello".write(to: text, atomically: true, encoding: .utf8)
        let dmg = dir.path("fake.dmg"); try "not really".write(to: dmg, atomically: true, encoding: .utf8)
        let pkg = dir.path("x.pkg"); try "xar!".write(to: pkg, atomically: true, encoding: .utf8)
        let app = dir.path("Fake.app"); try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let fw = dir.path("Z.framework"); try FileManager.default.createDirectory(at: fw, withIntermediateDirectories: true)
        let macho = try makeUnsignedMachO(in: dir)

        #expect(ItemKind.classify(text) == .other)
        #expect(ItemKind.classify(dmg) == .diskImage)
        #expect(ItemKind.classify(pkg) == .installerPackage)
        #expect(ItemKind.classify(app) == .appBundle)
        #expect(ItemKind.classify(fw) == .otherBundle)
        #expect(ItemKind.classify(macho) == .machO)
        #expect(ItemKind.classify(dir.path("missing")) == .other)
        #expect(ItemKind.appBundle.isCode && ItemKind.machO.isCode && ItemKind.otherBundle.isCode)
        #expect(!ItemKind.diskImage.isCode && !ItemKind.other.isCode && !ItemKind.installerPackage.isCode)
    }

    @Test func machOMagics() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let magics: [[UInt8]] = [[0xfe,0xed,0xfa,0xce],[0xfe,0xed,0xfa,0xcf],[0xce,0xfa,0xed,0xfe],
                                 [0xcf,0xfa,0xed,0xfe],[0xca,0xfe,0xba,0xbe],[0xbe,0xba,0xfe,0xca]]
        for (i, m) in magics.enumerated() {
            let f = dir.path("m\(i)")
            try Data(m + [0, 0, 0, 0]).write(to: f)
            #expect(ItemKind.classify(f) == .machO)
        }
        let short = dir.path("short"); try Data([0xfe, 0xed]).write(to: short)
        #expect(ItemKind.classify(short) == .other)
    }
}
