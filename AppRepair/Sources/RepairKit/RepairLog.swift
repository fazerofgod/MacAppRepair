import Foundation
import os

/// Journal fichier (`~/Library/Logs/AppRepair/app.log`, rotation 1 Mo, 3 fichiers) + os.Logger. Thread-safe.
public final class RepairLog: @unchecked Sendable {
    public enum Level: String, Sendable { case info = "INFO", warning = "WARN", error = "ERROR" }

    public static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/AppRepair", isDirectory: true)
    public static let shared = RepairLog()

    public let fileURL: URL
    private let maxBytes: Int
    private let fileCount: Int
    private let lock = NSLock()
    private let logger = Logger(subsystem: "fr.apprepair.RepairKit", category: "repair")
    private let formatter = ISO8601DateFormatter()

    public init(directory: URL = RepairLog.defaultDirectory, maxBytes: Int = 1_000_000, fileCount: Int = 3) {
        self.fileURL = directory.appendingPathComponent("app.log")
        self.maxBytes = maxBytes
        self.fileCount = max(1, fileCount)
    }

    public func log(_ level: Level = .info, _ message: String) {
        switch level {
        case .info: logger.info("\(message, privacy: .public)")
        case .warning: logger.warning("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        rotateIfNeeded(fm)
        let line = "\(formatter.string(from: Date())) | \(level.rawValue) | \(message)\n"
        if !fm.fileExists(atPath: fileURL.path) { fm.createFile(atPath: fileURL.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: fileURL) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(line.utf8))
        }
    }

    private func rotated(_ i: Int) -> URL { i == 0 ? fileURL : URL(fileURLWithPath: fileURL.path + ".\(i)") }

    private func rotateIfNeeded(_ fm: FileManager) {
        guard let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size]) as? Int, size >= maxBytes else { return }
        try? fm.removeItem(at: rotated(fileCount - 1))
        if fileCount > 1 {
            for i in stride(from: fileCount - 2, through: 0, by: -1) {
                try? fm.moveItem(at: rotated(i), to: rotated(i + 1))
            }
        }
    }
}
