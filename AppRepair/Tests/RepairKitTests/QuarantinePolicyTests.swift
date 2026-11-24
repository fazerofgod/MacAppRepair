import Foundation
import Testing
@testable import RepairKit

struct QuarantinePolicyTests {
    @Test(arguments: [
        ("0081;5f0b1c2d;Safari;UUID", UInt32(0x81), false),
        ("00c1;5f0b1c2d;Safari;UUID", UInt32(0xC1), true),
        ("01c1;5f0b1c2d;Firefox;UUID", UInt32(0x1C1), true),
        ("03c1;5f0b1c2d;Chrome;UUID", UInt32(0x3C1), true),
        ("0381;5f0b1c2d;Chrome;UUID", UInt32(0x381), false),
    ])
    func parsesFlags(value: String, flags: UInt32, approved: Bool) {
        #expect(QuarantinePolicy.parseFlags(value) == flags)
        #expect((flags & QuarantinePolicy.userApprovedBit != 0) == approved)
    }

    @Test func rejectsGarbageFlags() {
        #expect(QuarantinePolicy.parseFlags("") == nil)
        #expect(QuarantinePolicy.parseFlags(";abc") == nil)
        #expect(QuarantinePolicy.parseFlags("zz;1;a;b") == nil)
    }

    @Test func decisionRule() {
        func remove(_ flags: UInt32?, _ sig: SignatureStatus, _ team: String?, force: Bool = false) -> Bool {
            QuarantinePolicy.shouldRemove(isQuarantined: true, flags: flags, signature: sig, teamIdentifier: team, force: force)
        }
        #expect(!remove(0x81, .valid, "ABCDE12345"))      // Developer ID valide
        #expect(!remove(0x381, .valid, "ABCDE12345"))
        #expect(!remove(0xC1, .notSigned, nil))           // approuvée
        #expect(remove(0x81, .valid, nil))                // ad-hoc
        #expect(remove(0x81, .notSigned, nil))
        #expect(remove(0x81, .invalid("x"), "ABCDE12345")) // signature invalide
        #expect(remove(nil, .valid, nil))
        #expect(remove(0x81, .valid, "ABCDE12345", force: true))
        #expect(!QuarantinePolicy.shouldRemove(isQuarantined: false, flags: nil, signature: .notSigned,
                                               teamIdentifier: nil, force: true))
    }

    @Test func diagnosisPlannedActionsFollowRule() {
        let url = URL(fileURLWithPath: "/tmp/X.app")
        let d = Diagnosis(url: url, displayName: "X", kind: .appBundle, isQuarantined: true, signature: .valid,
                          quarantineFlags: 0x381, teamIdentifier: "ABCDE12345")
        #expect(d.plannedActions.isEmpty)
        #expect(d.isQuarantineBenign && !d.isQuarantineUserApproved)
        #expect(d.plannedActions(for: RepairOptions(forceQuarantineRemoval: true)) == [.removeQuarantine])
        var bad = d; bad.teamIdentifier = nil
        #expect(bad.plannedActions == [.removeQuarantine])
    }

    @Test func summarizesThousandsOfLines() {
        let stderr = (1...1000).map { "xattr: [Errno 1] Operation not permitted: '/Applications/X.app/Contents/f\($0)'" }
            .joined(separator: "\n")
        let s = ErrorSummary.summarize(stderr)
        #expect(s.contains("Operation not permitted"))
        #expect(s.contains("1000 fichiers"))
        #expect(s.contains("/Applications/X.app/Contents/f1"))
        #expect(s.contains("… et 997 autres"))
        #expect(!s.contains("f4,") && s.count < 300)
    }

    @Test func privilegedQuarantineCommandIsTargeted() {
        let cmd = QuarantineCleaner.privilegedCommand(for: "/Applications/It's.app")
        #expect(!cmd.contains("-dr"))
        #expect(cmd.contains("-xattrname"))
        #expect(cmd[1] == "/Applications/It's.app")
    }
}
