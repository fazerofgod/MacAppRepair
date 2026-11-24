import Foundation

/// Exécute un travail bloquant hors du pool coopératif Swift.
func offload<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { cont in
        DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: work()) }
    }
}

func offloadThrowing<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { cont in
        DispatchQueue.global(qos: .userInitiated).async {
            cont.resume(with: Result { try work() })
        }
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}

/// Résultat d'un sous-processus.
public struct ProcessResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public init(status: Int32, stdout: String, stderr: String) {
        self.status = status; self.stdout = stdout; self.stderr = stderr
    }
}

/// Lance un exécutable sans shell, arguments en tableau.
enum ProcessRunner {
    /// `input` : texte envoyé sur stdin (ex. « Y\n » pour accepter la licence d'un DMG) ; sinon stdin est /dev/null.
    static func run(_ executable: String, _ arguments: [String], currentDirectory: URL? = nil,
                    input: String? = nil) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe = input == nil ? nil : Pipe()
        process.standardInput = inPipe ?? FileHandle.nullDevice
        try process.run()
        if let inPipe, let input {
            // Les petites entrées tiennent dans le tampon du tube : pas de blocage même si l'outil ne lit pas.
            try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? inPipe.fileHandleForWriting.close()
        }

        let outBox = LockedBox(Data()), errBox = LockedBox(Data())
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            let d = outPipe.fileHandleForReading.readDataToEndOfFile()
            outBox.withLock { $0 = d }
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            let d = errPipe.fileHandleForReading.readDataToEndOfFile()
            errBox.withLock { $0 = d }
            group.leave()
        }
        process.waitUntilExit()
        group.wait()
        return ProcessResult(
            status: process.terminationStatus,
            stdout: String(decoding: outBox.withLock { $0 }, as: UTF8.self),
            stderr: String(decoding: errBox.withLock { $0 }, as: UTF8.self)
        )
    }
}

/// Accès aux attributs étendus (toujours XATTR_NOFOLLOW).
enum XAttr {
    static let quarantine = "com.apple.quarantine"
    static let whereFroms = "com.apple.metadata:kMDItemWhereFroms"

    enum Presence { case present, absent, failed(Int32) }

    static func presence(_ path: String, _ name: String) -> Presence {
        if getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW) >= 0 { return .present }
        let e = errno
        return e == ENOATTR ? .absent : .failed(e)
    }

    static func read(_ path: String, _ name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { return nil }
        if size == 0 { return Data() }
        var buffer = [UInt8](repeating: 0, count: size)
        let n = getxattr(path, name, &buffer, size, 0, XATTR_NOFOLLOW)
        guard n >= 0 else { return nil }
        return Data(buffer[0..<n])
    }

    /// Retourne 0 en cas de succès, sinon errno.
    static func remove(_ path: String, _ name: String) -> Int32 {
        removexattr(path, name, XATTR_NOFOLLOW) == 0 ? 0 : errno
    }
}
