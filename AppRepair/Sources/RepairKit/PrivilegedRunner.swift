import Foundation

/// Exécution d'un lot de commandes en administrateur via UNE seule invite (osascript).
public struct PrivilegedRunner: Sendable {
    public init() {}

    /// Quote POSIX simple : `'` → `'\''`.
    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Construit le script AppleScript. Les commandes sont séparées par `;` (et non `&&`) : on veut exécuter
    /// TOUTES les commandes même si l'une échoue ; chaque échec positionne `rc=1` et le script se termine par
    /// `exit $rc`, donc le code de sortie agrégé est non nul si au moins une commande a échoué.
    public static func appleScript(for commands: [[String]]) -> String {
        let body = commands.map { cmd in cmd.map(shellQuote).joined(separator: " ") + " || rc=1" }
        let shell = (["rc=0"] + body + ["exit $rc"]).joined(separator: "; ")
        return "do shell script \"\(appleScriptEscape(shell))\" with administrator privileges"
    }

    /// Lève `.adminCancelled` si l'utilisateur annule (-128).
    @discardableResult
    public func run(_ commands: [[String]]) async throws -> String {
        guard !commands.isEmpty else { return "" }
        let script = Self.appleScript(for: commands)
        let result = try await offloadThrowing { try ProcessRunner.run("/usr/bin/osascript", ["-e", script]) }
        if result.status == 0 { return result.stdout }
        if result.stderr.contains("(-128)") || result.stderr.contains("User canceled") { throw RepairError.adminCancelled }
        let full = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        throw RepairError.toolFailure(
            summary: "Commande administrateur échouée (\(result.status)) : " + ErrorSummary.summarize(full),
            fullDetail: full)
    }
}
