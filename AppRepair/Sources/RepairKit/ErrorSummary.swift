import Foundation

/// Résumé lisible de la sortie d'erreur (stderr) d'un outil externe : des milliers de lignes
/// « xattr: [Errno 1] Operation not permitted: '…' » deviennent un message court.
public enum ErrorSummary {
    private static let knownKinds = [
        "Operation not permitted", "Permission denied", "Read-only file system",
        "No such file or directory", "Not a directory", "Is a directory",
    ]

    /// Chemin cité dans une ligne d'erreur : entre apostrophes, sinon dernier segment commençant par « / ».
    static func extractPath(_ line: String) -> String? {
        if let first = line.firstIndex(of: "'"), let last = line.lastIndex(of: "'"), first < last {
            let p = String(line[line.index(after: first)..<last])
            if p.hasPrefix("/") { return p }
        }
        if let r = line.range(of: ": /", options: .backwards) {
            return String(line[line.index(after: r.lowerBound)...]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static func extractKind(_ line: String) -> String {
        if let k = knownKinds.first(where: { line.contains($0) }) { return k }
        // Repli : texte avant le chemin, sans préfixe d'outil ni « [Errno N] ».
        var text = line
        if let r = text.range(of: "'") { text = String(text[..<r.lowerBound]) }
        text = text.replacingOccurrences(of: #"\[Errno \d+\]"#, with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
        return text.isEmpty ? "Erreur" : text
    }

    public static func summarize(_ stderr: String, maxPaths: Int = 3) -> String {
        let lines = stderr.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "" }

        var counts: [String: Int] = [:]
        var paths: [String] = []
        var seenPaths = Set<String>()
        var orphans: [String] = []
        for line in lines {
            guard let p = extractPath(line) else { orphans.append(line); continue }
            counts[extractKind(line), default: 0] += 1
            if seenPaths.insert(p).inserted { paths.append(p) }
        }
        // Pas de chemins exploitables : on garde les premières lignes, tronquées.
        guard let dominant = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key else {
            let head = orphans.prefix(maxPaths).map { $0.count > 200 ? String($0.prefix(200)) + "…" : $0 }
            let rest = orphans.count - head.count
            return head.joined(separator: "\n") + (rest > 0 ? "\n… et \(rest) autres lignes" : "")
        }
        let n = paths.count
        var s = "\(dominant) — \(n) fichier\(n > 1 ? "s" : "") concerné\(n > 1 ? "s" : "")"
        s += " : " + paths.prefix(maxPaths).joined(separator: ", ")
        if n > maxPaths { s += " … et \(n - maxPaths) autres" }
        return s
    }
}
