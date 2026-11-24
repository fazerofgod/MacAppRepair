import Foundation
import AppKit
import RepairKit

let usage = """
Usage :
  apprepair diagnose [--deep] <chemins…>
  apprepair repair [--dry-run] [--full-check] [--force-sign] [--no-sign] [--force-quarantine] [--jobs N]
                   [--report md|json] [--output FICHIER] <chemins…>
  apprepair install [--dest DIR] [--no-sign] [--force-sign] [--force-quarantine] [--full-check] <fichier.dmg>
  apprepair scan [--report md|json] [--output FICHIER]

install : monte l'image disque, copie ses apps (toutes celles de la racine) dans DIR (défaut : /Applications si
          inscriptible, sinon ~/Applications), répare la copie, puis démonte l'image. Une version déjà présente
          est mise à la Corbeille (refusé si elle est en cours d'exécution).
--report : rapport Markdown ou JSON, sur la sortie standard ou dans --output.
"""

func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
}

func printTable(_ header: [String], _ rows: [[String]]) {
    var widths = header.map(\.count)
    for r in rows { for (i, c) in r.enumerated() { widths[i] = max(widths[i], c.count) } }
    func line(_ cells: [String]) -> String {
        cells.enumerated().map { i, c in i == cells.count - 1 ? c : pad(c, widths[i]) }.joined(separator: "  ")
    }
    print(line(header))
    print(line(widths.map { String(repeating: "-", count: $0) }))
    for r in rows { print(line(r)) }
}

func row(_ d: Diagnosis) -> [String] {
    let name = d.bundleVersion.map { "\(d.displayName) \($0)" } ?? d.displayName
    let quarantine = !d.exists ? "-" : d.isQuarantined ? "oui" + (d.quarantineAgent.map { " (\($0))" } ?? "") + (d.isQuarantineBenign ? " bénigne" : "") : "non"
    let sig: String
    if case .invalid(let m) = d.signature { sig = "Invalide : " + (m.count > 50 ? String(m.prefix(50)) + "…" : m) } else { sig = d.signature.label }
    let actions = d.plannedActions.map(\.label).joined(separator: " + ")
    return [name, d.exists ? d.kind.label : "Introuvable", quarantine, sig, actions.isEmpty ? "rien à faire" : actions]
}

let tableHeader = ["ÉLÉMENT", "TYPE", "QUARANTAINE", "SIGNATURE", "ACTIONS PRÉVUES"]

func urls(from paths: [String]) -> [URL] {
    paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
}

func runDiagnose(_ args: [String]) async -> Int32 {
    var deep = false
    var paths: [String] = []
    for a in args { if a == "--deep" { deep = true } else if a.hasPrefix("--") { err("Option inconnue : \(a)"); return 2 } else { paths.append(a) } }
    guard !paths.isEmpty else { err(usage); return 2 }
    let diagnoser = Diagnoser()
    var diagnoses: [Diagnosis] = []
    for u in urls(from: paths) { diagnoses.append(await diagnoser.diagnose(u, deepSignatureCheck: deep)) }
    printTable(tableHeader, diagnoses.map(row))
    for d in diagnoses {
        if let p = d.problem { print("! \(d.displayName) : \(p.message)") }
        if !d.whereFroms.isEmpty { print("  \(d.displayName) provient de : \(d.whereFroms.joined(separator: ", "))") }
    }
    return diagnoses.contains { !$0.exists } ? 1 : 0
}

func describe(_ o: RepairOutcome) -> String {
    switch o {
    case .repaired(let acts):
        let parts = acts.map { a -> String in
            switch a {
            case .removedQuarantine(let n): return "quarantaine retirée (\(n) fichier(s))"
            case .signedAdHoc: return "signé ad-hoc"
            case .removedQuarantineAsAdmin: return "quarantaine retirée (admin)"
            case .signedAdHocAsAdmin: return "signé ad-hoc (admin)"
            }
        }
        return "✓ réparé : " + parts.joined(separator: ", ")
    case .alreadyOK: return "= déjà en ordre"
    case .skipped(let m): return "– ignoré : \(m)"
    case .failed(let m): return "✗ ÉCHEC : \(m)"
    case .wouldDo(let a): return "~ (simulation) ferait : " + a.map(\.label).joined(separator: " + ")
    }
}

func describe(_ v: PreflightVerdict) -> String {
    switch v {
    case .nothingToDo: return "Rien à faire"
    case .ready(let a): return "Prêt : " + a.map(\.label).joined(separator: " + ")
    case .needsPassword(let a): return "Mot de passe requis : " + a.map(\.label).joined(separator: " + ")
    case .blocked(let b): return "Bloqué : " + b.message
    }
}

/// Valeur de `--report` ; nil (avec message) si invalide.
func parseReportFormat(_ value: String?) -> ReportFormat? {
    if let value, let f = ReportFormat(fileExtension: value) { return f }
    err("--report attend « md » ou « json »")
    return nil
}

/// Écrit le rapport dans `output`, ou sur la sortie standard.
func emitReport(_ report: RunReport, format: ReportFormat, output: String?) -> Int32 {
    let text = format.render(report)
    guard let output else { print(text); return 0 }
    do {
        try text.write(to: URL(fileURLWithPath: output), atomically: true, encoding: .utf8)
        err("Rapport écrit : \(output)")
        return 0
    } catch {
        err("Écriture du rapport impossible : \(error.localizedDescription)")
        return 1
    }
}

func runRepair(_ args: [String]) async -> Int32 {
    var options = RepairOptions()
    var reportFormat: ReportFormat?
    var output: String?
    var paths: [String] = []
    var i = 0
    var noSign = false
    while i < args.count {
        let a = args[i]
        switch a {
        case "--dry-run": options.dryRun = true
        case "--force-sign": options.forceSign = true
        case "--force-quarantine": options.forceQuarantineRemoval = true
        case "--full-check": options.fullSignatureCheck = true
        case "--no-sign": noSign = true; options.signIfInvalid = false
        case "--jobs":
            i += 1
            guard i < args.count, let n = Int(args[i]), n > 0 else { err("--jobs attend un entier > 0"); return 2 }
            options.maxConcurrency = n
        case "--report":
            i += 1
            guard let f = parseReportFormat(i < args.count ? args[i] : nil) else { return 2 }
            reportFormat = f
        case "--output":
            i += 1
            guard i < args.count else { err("--output attend un chemin"); return 2 }
            output = args[i]
        default:
            if a.hasPrefix("--") { err("Option inconnue : \(a)"); return 2 }
            paths.append(a)
        }
        i += 1
    }
    if noSign && options.forceSign { err("--no-sign et --force-sign sont incompatibles."); return 2 }
    if output != nil && reportFormat == nil { err("--output nécessite --report"); return 2 }
    guard !paths.isEmpty else { err(usage); return 2 }

    var summary = RepairSummary()
    var order: [URL] = []
    var diagnoses: [URL: Diagnosis] = [:]
    var results: [URL: RepairResult] = [:]
    // Rapport sur stdout (sans --output) : progression et récapitulatif vont sur stderr pour garder un rapport exploitable.
    let reportOnStdout = reportFormat != nil && output == nil
    func say(_ s: String) { if reportOnStdout { err(s) } else { print(s) } }
    for await event in RepairEngine().run(urls(from: paths), options: options) {
        switch event {
        case .started(let u, let step): say("→ \(u.lastPathComponent) : \(step)")
        case .finished(let r):
            results[r.url] = r
            say("\(r.url.lastPathComponent) : \(r.preflight.map(describe) ?? describe(r.outcome))")
        case .allDone(let s): summary = s
        case .diagnosed(let d):
            if diagnoses[d.url] == nil { order.append(d.url) }
            diagnoses[d.url] = d
        case .progress: break
        }
    }
    say("\nRécapitulatif : \(summary.total) élément(s) — \(summary.repaired) réparé(s), \(summary.alreadyOK) déjà en ordre, "
          + "\(summary.skipped) ignoré(s), \(summary.wouldDo) simulé(s), \(summary.failed) échec(s).")
    if let reportFormat {
        let items = order.compactMap { u in diagnoses[u].map { ($0, results[u]) } }
        let code = emitReport(RunReport(options: options, items: items), format: reportFormat, output: output)
        if code != 0 { return code }
    }
    return summary.failed > 0 ? 1 : 0
}

func runScan(_ args: [String]) async -> Int32 {
    var reportFormat: ReportFormat?
    var output: String?
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--report":
            i += 1
            guard let f = parseReportFormat(i < args.count ? args[i] : nil) else { return 2 }
            reportFormat = f
        case "--output":
            i += 1
            guard i < args.count else { err("--output attend un chemin"); return 2 }
            output = args[i]
        default: err("Option inconnue : \(args[i])"); return 2
        }
        i += 1
    }
    if output != nil && reportFormat == nil { err("--output nécessite --report"); return 2 }

    var latest: [URL: Diagnosis] = [:]
    for await d in AppScanner().scan() { latest[d.url] = d }
    let rows = latest.values.sorted { $0.url.path < $1.url.path }
    if let reportFormat {
        // Avec --report sur stdout, seul le rapport est écrit (sortie exploitable telle quelle).
        return emitReport(RunReport(scan: rows), format: reportFormat, output: output)
    }
    printTable(tableHeader, rows.map(row))
    print("\n\(rows.count) app(s).")
    return 0
}

func runInstall(_ args: [String]) async -> Int32 {
    var options = RepairOptions()
    var dest: URL?
    var paths: [String] = []
    var i = 0
    while i < args.count {
        let a = args[i]
        switch a {
        case "--dest":
            i += 1
            guard i < args.count else { err("--dest attend un dossier"); return 2 }
            dest = URL(fileURLWithPath: args[i], isDirectory: true).standardizedFileURL
        case "--no-sign": options.signIfInvalid = false
        case "--force-sign": options.forceSign = true
        case "--force-quarantine": options.forceQuarantineRemoval = true
        case "--full-check": options.fullSignatureCheck = true
        default:
            if a.hasPrefix("--") { err("Option inconnue : \(a)"); return 2 }
            paths.append(a)
        }
        i += 1
    }
    if !options.signIfInvalid && options.forceSign { err("--no-sign et --force-sign sont incompatibles."); return 2 }
    guard paths.count == 1 else { err("install attend exactement un fichier .dmg.\n" + usage); return 2 }

    let installer = DMGInstaller(isRunning: { _, bundleID in
        guard let bundleID else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    })
    do {
        let result = try await installer.install(dmg: URL(fileURLWithPath: paths[0]).standardizedFileURL,
                                                 destination: dest, options: options) { print("→ \($0)") }
        var failed = false
        for inst in result.installations {
            print("\(inst.app.path) : installé — \(describe(inst.repair.outcome))")
            if case .failed = inst.repair.outcome { failed = true }
        }
        return failed ? 1 : 0
    } catch {
        err("✗ \(error.localizedDescription)")
        return 1
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let code: Int32
switch args.first {
case "diagnose": code = await runDiagnose(Array(args.dropFirst()))
case "repair": code = await runRepair(Array(args.dropFirst()))
case "scan": code = await runScan(Array(args.dropFirst()))
case "install": code = await runInstall(Array(args.dropFirst()))
case "-h", "--help", "help": print(usage); code = 0
default: err(usage); code = 2
}
exit(code)
