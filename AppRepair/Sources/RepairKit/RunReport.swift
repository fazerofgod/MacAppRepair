import Foundation

public enum ReportFormat: String, Sendable, CaseIterable {
    case markdown, json

    public var fileExtension: String { self == .markdown ? "md" : "json" }
    public var label: String { self == .markdown ? "Markdown" : "JSON" }

    /// Format déduit d'une extension de fichier (`md`, `markdown`, `json`) ; nil sinon.
    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "md", "markdown": self = .markdown
        case "json": self = .json
        default: return nil
        }
    }

    public func render(_ report: RunReport) -> String { self == .markdown ? report.markdown() : report.json() }
}

/// Rapport d'exécution exportable (Markdown / JSON) : éléments traités et/ou résultats d'un scan.
public struct RunReport: Codable, Sendable, Equatable {
    public struct Options: Codable, Sendable, Equatable {
        public var removeQuarantine: Bool
        public var signIfInvalid: Bool
        public var forceSign: Bool
        public var forceQuarantineRemoval: Bool
        public var fullSignatureCheck: Bool
        public var dryRun: Bool
        public init(_ o: RepairOptions) {
            removeQuarantine = o.removeQuarantine; signIfInvalid = o.signIfInvalid; forceSign = o.forceSign
            forceQuarantineRemoval = o.forceQuarantineRemoval; fullSignatureCheck = o.fullSignatureCheck; dryRun = o.dryRun
        }
    }

    public struct Item: Codable, Sendable, Equatable {
        public var name: String
        public var path: String
        public var kind: String
        public var bundleID: String?
        public var signature: String
        public var quarantined: Bool
        public var plannedActions: [String]
        /// Verdict de « Vérifier » (simulation), s'il y en a un.
        public var verification: String?
        /// Résultat de la réparation, s'il y en a un.
        public var result: String?
        public var error: String?
        /// Sortie complète de l'outil externe (`RepairResult.fullErrorDetail`).
        public var errorDetail: String?

        public init(diagnosis d: Diagnosis, result r: RepairResult? = nil, options: RepairOptions = RepairOptions()) {
            name = d.displayName; path = d.url.path; kind = d.kind.label; bundleID = d.bundleID
            signature = d.signature.label; quarantined = d.isQuarantined
            plannedActions = d.plannedActions(for: options).map(\.label)
            verification = r?.preflight.map(Self.describe)
            result = r.map { Self.describe($0.outcome) }
            if let r, case .failed(let message) = r.outcome { error = message; errorDetail = r.fullErrorDetail }
            else if d.problem != nil, r == nil { error = d.problem?.message }
        }

        static func describe(_ v: PreflightVerdict) -> String {
            switch v {
            case .nothingToDo: return "Rien à faire"
            case .ready(let a): return "Prêt : " + a.map(\.label).joined(separator: " + ")
            case .needsPassword(let a): return "Mot de passe requis : " + a.map(\.label).joined(separator: " + ")
            case .blocked(let b): return "Bloqué : " + b.message
            }
        }

        static func describe(_ o: RepairOutcome) -> String {
            switch o {
            case .repaired(let acts):
                return "Réparé : " + acts.map { a -> String in
                    switch a {
                    case .removedQuarantine(let n): return "quarantaine retirée (\(n) fichier(s))"
                    case .signedAdHoc: return "signé (ad-hoc)"
                    case .removedQuarantineAsAdmin: return "quarantaine retirée (admin)"
                    case .signedAdHocAsAdmin: return "signé (ad-hoc, admin)"
                    }
                }.joined(separator: ", ")
            case .alreadyOK: return "Déjà en ordre"
            case .skipped(let why): return "Ignoré : \(why)"
            case .failed(let m): return "Échec : \(m)"
            case .wouldDo(let a): return "Simulation : " + a.map(\.label).joined(separator: " + ")
            }
        }
    }

    public struct Totals: Codable, Sendable, Equatable {
        public var items = 0, repaired = 0, alreadyOK = 0, skipped = 0, failed = 0, simulated = 0, notProcessed = 0
        public var scanned = 0, scanWithProblems = 0
    }

    public var date: Date
    public var appVersion: String?
    public var machine: String
    public var options: Options
    public var items: [Item]
    public var scan: [Item]
    public var totals: Totals

    /// `items` : éléments de l'onglet Réparer avec leur résultat éventuel ; `scan` : diagnostics du scanner.
    public init(date: Date = Date(), appVersion: String? = RunReport.bundleVersion(), machine: String = RunReport.machineDescription(),
                options: RepairOptions = RepairOptions(), items: [(Diagnosis, RepairResult?)] = [], scan: [Diagnosis] = []) {
        self.date = date; self.appVersion = appVersion; self.machine = machine
        self.options = Options(options)
        self.items = items.map { Item(diagnosis: $0.0, result: $0.1, options: options) }
        self.scan = scan.map { Item(diagnosis: $0, options: options) }
        var t = Totals()
        t.items = self.items.count
        for i in self.items {
            guard let r = i.result else { t.notProcessed += 1; continue }
            if r.hasPrefix("Réparé") { t.repaired += 1 }
            else if r.hasPrefix("Déjà") { t.alreadyOK += 1 }
            else if r.hasPrefix("Ignoré") { t.skipped += 1 }
            else if r.hasPrefix("Échec") { t.failed += 1 }
            else if r.hasPrefix("Simulation") { t.simulated += 1 }
        }
        t.scanned = self.scan.count
        t.scanWithProblems = self.scan.filter { $0.error != nil }.count
        self.totals = t
    }

    public var isEmpty: Bool { items.isEmpty && scan.isEmpty }

    /// `CFBundleShortVersionString` du bundle principal, nil hors .app (CLI, tests).
    public static func bundleVersion() -> String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    public static func machineDescription() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    // MARK: JSON

    /// JSON lisible : clés triées, dates ISO 8601.
    public func json() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Markdown

    public func markdown() -> String {
        var out = ["# App Repair — rapport", ""]
        out.append("- **Date** : \(ISO8601DateFormatter().string(from: date))")
        if let appVersion { out.append("- **Version** : \(appVersion)") }
        out.append("- **Machine** : \(machine)")
        out.append("- **Options** : " + optionsSummary)
        out.append("")
        if !items.isEmpty {
            out += ["## Éléments (\(items.count))", ""] + Self.table(items, withResult: true) + [""]
        }
        if !scan.isEmpty {
            out += ["## Scan (\(scan.count) app(s))", ""] + Self.table(scan, withResult: false) + [""]
        }
        out += ["## Totaux", ""]
        if !items.isEmpty {
            out.append("- Éléments : \(totals.items) — \(totals.repaired) réparé(s), \(totals.alreadyOK) déjà en ordre, "
                       + "\(totals.skipped) ignoré(s), \(totals.simulated) simulé(s), \(totals.failed) échec(s), "
                       + "\(totals.notProcessed) non traité(s)")
        }
        if !scan.isEmpty { out.append("- Scan : \(totals.scanned) app(s), \(totals.scanWithProblems) avec problème") }
        let failures = (items + scan).filter { $0.error != nil }
        if !failures.isEmpty {
            out += ["", "## Erreurs détaillées", ""]
            for f in failures {
                out += ["### \(Self.inline(f.name))", "", "- Chemin : `\(f.path)`", "- Message : \(Self.inline(f.error ?? ""))"]
                if let d = f.errorDetail, !d.isEmpty { out += ["", Self.fenced(d)] }
                out.append("")
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private var optionsSummary: String {
        let o = options
        let flags = [("retirer la quarantaine", o.removeQuarantine), ("signer si invalide", o.signIfInvalid),
                     ("forcer la signature", o.forceSign), ("forcer le retrait de la quarantaine", o.forceQuarantineRemoval),
                     ("vérification complète", o.fullSignatureCheck), ("simulation", o.dryRun)]
        let on = flags.filter(\.1).map(\.0)
        return on.isEmpty ? "aucune" : on.joined(separator: ", ")
    }

    private static func table(_ rows: [Item], withResult: Bool) -> [String] {
        var header = ["Élément", "Chemin", "Type", "Bundle ID", "Signature", "Quarantaine", "Actions prévues"]
        if withResult { header += ["Vérification", "Résultat"] }
        var lines = ["| " + header.joined(separator: " | ") + " |", "|" + header.map { _ in " --- " }.joined(separator: "|") + "|"]
        for r in rows {
            var cells = [r.name, r.path, r.kind, r.bundleID ?? "—", r.signature, r.quarantined ? "oui" : "non",
                         r.plannedActions.isEmpty ? "—" : r.plannedActions.joined(separator: ", ")]
            if withResult { cells += [r.verification ?? "—", r.result ?? "—"] }
            lines.append("| " + cells.map(cell).joined(separator: " | ") + " |")
        }
        return lines
    }

    /// Cellule de tableau : `|` échappé, retours à la ligne aplatis.
    static func cell(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    private static func inline(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    /// Bloc de code dont la clôture est plus longue que toute suite de ` du contenu.
    private static func fenced(_ s: String) -> String {
        var longest = 0, run = 0
        for ch in s { if ch == "`" { run += 1; longest = max(longest, run) } else { run = 0 } }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return "\(fence)\n\(s)\n\(fence)"
    }
}
