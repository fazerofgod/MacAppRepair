import Foundation
@testable import RepairKit

/// Dossier temporaire supprimé à la fin du test (via `defer { dir.remove() }`).
struct TempDir {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("apprepair-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func remove() { try? FileManager.default.removeItem(at: url) }
    func path(_ name: String) -> URL { url.appendingPathComponent(name) }
}

let quarantineValue = "0083;5f0b1c2d;Safari;00000000-0000-0000-0000-000000000000"

func setXattr(_ path: String, _ name: String, _ value: String) {
    let bytes = Array(value.utf8)
    _ = setxattr(path, name, bytes, bytes.count, 0, 0)
}

func hasXattr(_ path: String, _ name: String) -> Bool {
    if case .present = XAttr.presence(path, name) { return true }
    return false
}

@discardableResult
func shell(_ exe: String, _ args: [String], cwd: URL? = nil) throws -> ProcessResult {
    try ProcessRunner.run(exe, args, currentDirectory: cwd)
}

/// Compile un petit Mach-O non signé avec `cc`.
func makeUnsignedMachO(in dir: TempDir, name: String = "hello") throws -> URL {
    let src = dir.path("\(name).c")
    try "int main(void){return 0;}\n".write(to: src, atomically: true, encoding: .utf8)
    let out = dir.path(name)
    let r = try shell("/usr/bin/cc", [src.path, "-o", out.path])
    guard r.status == 0 else { throw RepairError.commandFailed(command: "cc", status: r.status, message: r.stderr) }
    _ = try shell("/usr/bin/codesign", ["--remove-signature", out.path])
    return out
}
