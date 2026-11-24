import Foundation
import Testing
@testable import RepairKit

struct PrivilegedRunnerTests {
    /// Extrait la chaîne AppleScript et la dé-échappe (`\\` → `\`, `\"` → `"`).
    static func shellPart(of script: String) -> String {
        let prefix = "do shell script \""
        let suffix = "\" with administrator privileges"
        precondition(script.hasPrefix(prefix) && script.hasSuffix(suffix))
        let inner = String(script.dropFirst(prefix.count).dropLast(suffix.count))
        var out = "", escaped = false
        for ch in inner {
            if escaped { out.append(ch); escaped = false }
            else if ch == "\\" { escaped = true }
            else { precondition(ch != "\""); out.append(ch) }
        }
        return out
    }

    @Test func trickyPathsSurviveQuoting() throws {
        let dir = try TempDir(); defer { dir.remove() }
        let nasty = "It's (a) \"test\"; $(touch x) \\ .app"
        let other = "`touch y` && touch z | $HOME *"
        let script = PrivilegedRunner.appleScript(for: [["/bin/echo", nasty], ["/bin/echo", other]])
        #expect(script.hasPrefix("do shell script \"") && script.hasSuffix("\" with administrator privileges"))

        let r = try shell("/bin/sh", ["-c", Self.shellPart(of: script)], cwd: dir.url)
        #expect(r.status == 0)
        #expect(r.stdout == nasty + "\n" + other + "\n")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
        #expect(leftovers.isEmpty, "rien ne doit avoir été exécuté : \(leftovers)")
    }

    @Test func aggregatedExitCodeRunsEverything() throws {
        let script = PrivilegedRunner.appleScript(for: [["/usr/bin/false"], ["/bin/echo", "after"]])
        let r = try shell("/bin/sh", ["-c", Self.shellPart(of: script)])
        #expect(r.stdout == "after\n")
        #expect(r.status != 0)
        let ok = try shell("/bin/sh", ["-c", Self.shellPart(of: PrivilegedRunner.appleScript(for: [["/usr/bin/true"]]))])
        #expect(ok.status == 0)
    }
}
