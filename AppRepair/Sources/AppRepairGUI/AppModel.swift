import SwiftUI
import AppKit
import Combine
import RepairKit
import UserNotifications

/// Élément de la liste « Réparer ».
struct RepairItem: Identifiable {
    enum State: Equatable {
        case idle
        case running(step: String)
        case done(RepairOutcome)
    }
    var diagnosis: Diagnosis
    var state: State = .idle
    /// Résultat final (message typé, détail complet) une fois l'élément traité.
    var result: RepairResult?
    /// Apps installées depuis cette image disque (renseigné après « Installer »).
    var installed: [URL] = []
    var id: URL { diagnosis.id }
}

/// Dernier traitement terminé (affiché dans l'icône de la barre des menus).
struct LastActivity: Equatable {
    enum Kind { case repaired, alreadyOK, blocked, failed, simulated, skipped, installed }
    var name: String
    var kind: Kind
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    enum Tab { case repair, scan }

    @Published var tab: Tab = .repair
    @Published var items: [RepairItem] = []
    @Published var isRunning = false
    @Published var dropTargeted = false
    @Published var onlyProblems = true
    @Published var selection = Set<URL>()
    /// Bandeau transitoire (copie, introuvable…).
    @Published var message: String?
    @Published var justCopied = false
    private var messageTask: Task<Void, Never>?

    // État d'interface éphémère (pas de @State disponible sans les macros SwiftUI)
    @Published var settingsOpen = false
    @Published var hoveredRow: URL?
    @Published var searchText = ""

    // Apps masquées (le magasin n'est pas observable : `hiddenApps` en est le reflet publié)
    private let hiddenStore = HiddenAppsStore()
    @Published var hiddenApps: [HiddenAppsStore.Entry] = []
    @Published var showHidden = false

    // Scanner
    @Published var scanResults: [Diagnosis] = []
    @Published var isScanning = false
    @Published var scanDuration: Double?
    @Published var hasScanned = false
    private var scanTask: Task<Void, Never>?
    var runTask: Task<Void, Never>?

    // Automatisation (voir AppModel+Automation.swift)
    @Published var lastActivity: LastActivity?
    @Published var menuDropTargeted = false
    let downloadsWatcher = DownloadsWatcher()
    var defaultsObserver: AnyCancellable?
    /// Dossier dont la surveillance a été demandée (même si l'ouverture a échoué) ; nil = surveillance désactivée.
    var attemptedWatchFolder: URL?

    // Options persistées (partagées avec la vue Réglages via @AppStorage)
    @AppStorage("removeQuarantine") var removeQuarantine = true
    @AppStorage("signIfInvalid") var signIfInvalid = true
    @AppStorage("forceSign") var forceSign = false
    @AppStorage("fullSignatureCheck") var fullSignatureCheck = false
    @AppStorage("maxConcurrency") var maxConcurrency = 4
    @AppStorage("forceQuarantineRemoval") var forceQuarantineRemoval = false

    init() { hiddenApps = hiddenStore.entries }

    func options(dryRun: Bool = false) -> RepairOptions {
        RepairOptions(removeQuarantine: removeQuarantine, signIfInvalid: signIfInvalid, forceSign: forceSign,
                      dryRun: dryRun, maxConcurrency: min(8, max(1, maxConcurrency)),
                      fullSignatureCheck: fullSignatureCheck,
                      forceQuarantineRemoval: forceQuarantineRemoval)
    }

    func plannedActions(_ d: Diagnosis) -> [PlannedAction] { d.plannedActions(for: options()) }

    func needsRepair(_ d: Diagnosis) -> Bool {
        // Diagnostic rapide (signature pas encore vérifiée) : on ne peut pas juger la quarantaine, on attend la passe complète.
        if !d.isComplete { return false }
        return !plannedActions(d).isEmpty || d.problem != nil
    }

    /// Dernier verdict de « Vérifier » : bloqué = exclu de la réparation.
    func isPreflightBlocked(_ item: RepairItem) -> Bool { item.result?.preflight?.isBlocked ?? false }

    private func isRepairable(_ item: RepairItem) -> Bool {
        !plannedActions(item.diagnosis).isEmpty && !isPreflightBlocked(item)
    }

    var repairableCount: Int { items.filter(isRepairable).count }

    /// Résumé « N prêt(s) · N mot de passe · N bloqué(s) » du dernier « Vérifier » (nil si aucun verdict).
    var preflightSummary: String? {
        var ready = 0, password = 0, blocked = 0, any = false
        for case let v? in items.map({ $0.result?.preflight }) {
            any = true
            switch v {
            case .ready: ready += 1
            case .needsPassword: password += 1
            case .blocked: blocked += 1
            case .nothingToDo: break
            }
        }
        guard any else { return nil }
        let parts = [ready > 0 ? "\(ready) prêt\(ready > 1 ? "s" : "")" : nil,
                     password > 0 ? "\(password) mot de passe" : nil,
                     blocked > 0 ? "\(blocked) bloqué\(blocked > 1 ? "s" : "")" : nil].compactMap { $0 }
        return parts.isEmpty ? "Rien à faire" : parts.joined(separator: " · ")
    }

    static func showLog() {
        let url = RepairLog.shared.fileURL
        RepairLog.shared.log(.info, "Ouverture du journal")
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }

    /// Ouvre la fenêtre Réglages (⌘,) ; sélecteur selon la version de macOS.
    static func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    // MARK: Liste Réparer

    /// « Choisir… » : sélecteur ouvert dans le dossier par défaut (repli sur le dossier personnel).
    func chooseFiles() {
        let urls = FileActions.pickItems()
        if !urls.isEmpty { add(urls: urls) }
    }

    /// Ajoute et diagnostique les URLs (sans doublon).
    func add(urls: [URL]) {
        let all = urls.map(\.standardizedFileURL)
        // Élément déjà présent : on efface son ancien verdict.
        for u in all { update(u) { $0.result = nil; $0.state = .idle; $0.installed = [] } }
        let fresh = all.filter { u in !items.contains { $0.id == u } }
        var seen = Set<URL>()
        for url in fresh where seen.insert(url).inserted {
            let quick = Diagnoser().quick(url)
            items.append(RepairItem(diagnosis: quick))
            let deep = options().fullSignatureCheck
            Task {
                let d = await Diagnoser().diagnose(url, deepSignatureCheck: false, validateResources: deep)
                // Un traitement lancé entre-temps (ex. depuis une notification) garde son résultat.
                update(url) { item in
                    item.diagnosis = d
                    if case .idle = item.state { item.result = nil }
                }
            }
        }
    }

    func clear() {
        guard !isRunning else { return }
        items.removeAll()
    }

    func cancel() { runTask?.cancel() }

    /// `explicitTargets` : cibles imposées (ex. sélection du scanner) ; le moteur les rediagnostique lui-même.
    func run(dryRun: Bool, explicitTargets: [URL]? = nil) {
        guard !isRunning else { return }
        let targets = explicitTargets
            ?? items.filter { dryRun || isRepairable($0) }.map(\.id)
        guard !targets.isEmpty else { return }
        for i in items.indices { if targets.contains(items[i].id) { items[i].state = .idle; items[i].result = nil } }
        isRunning = true
        let opts = options(dryRun: dryRun)
        runTask = Task {
            var summary: RepairSummary?
            for await event in RepairEngine().run(targets, options: opts) {
                switch event {
                case .diagnosed(let d): update(d.id) { $0.diagnosis = d }
                case .started(let u, let step): update(u) { $0.state = .running(step: step) }
                case .finished(let r):
                    update(r.url) { $0.state = .done(r.outcome); $0.result = r }
                    recordActivity(r)
                case .allDone(let s): summary = s
                case .progress: break
                }
            }
            // Annulation : on retire l'état « en cours » des lignes restantes.
            for i in items.indices { if case .running = items[i].state { items[i].state = .idle } }
            isRunning = false
            if !Task.isCancelled, !dryRun, let s = summary { Self.notify(s) }
        }
    }

    func update(_ url: URL, _ change: (inout RepairItem) -> Void) {
        if let i = items.firstIndex(where: { $0.id == url }) { change(&items[i]) }
    }

    // MARK: Erreurs (copie)

    /// Entrée de rapport d'un élément en échec de réparation.
    func errorEntry(for item: RepairItem) -> ErrorReport.Entry? {
        guard let r = item.result, case .failed(let msg) = r.outcome else { return nil }
        return ErrorReport.Entry(name: item.diagnosis.displayName, path: item.diagnosis.url.path,
                                 message: msg, detail: r.fullErrorDetail)
    }

    var failedItems: [RepairItem] { items.filter { errorEntry(for: $0) != nil } }

    /// Échecs de réparation + problèmes du scan des apps non masquées (sans doublon de chemin).
    var allErrorEntries: [ErrorReport.Entry] {
        var entries = failedItems.compactMap { errorEntry(for: $0) }
        var seen = Set(entries.map(\.path))
        for d in scanResults where !isHidden(d) {
            guard let p = d.problem, seen.insert(d.url.path).inserted else { continue }
            entries.append(ErrorReport.Entry(name: d.displayName, path: d.url.path, message: p.message))
        }
        return entries
    }

    func copyError(_ item: RepairItem) {
        if let e = errorEntry(for: item) { copy([e]) }
    }

    func copyAllErrors() { copy(allErrorEntries) }

    private func copy(_ entries: [ErrorReport.Entry]) {
        guard !entries.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        if pb.setString(ErrorReport.format(entries), forType: .string) {
            flash("✓ \(entries.count) erreur(s) copiée(s)", copied: true)
        } else {
            flash("Copie impossible (presse-papiers indisponible)")
        }
    }

    // MARK: Message transitoire

    /// Message affiché ~2 s dans le bandeau ; `justCopied` fait passer le bouton de copie à « Copié ✓ ».
    func flash(_ text: String, copied: Bool = false) {
        message = text
        justCopied = copied
        messageTask?.cancel()
        messageTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            message = nil
            justCopied = false
        }
    }

    // MARK: Ouvrir / afficher dans le Finder

    func open(_ url: URL, name: String) {
        if FileActions.open(url) == .notFound { flash("Introuvable : \(name)") }
    }

    func reveal(_ url: URL, name: String) {
        if FileActions.reveal(url) == .notFound { flash("Introuvable : \(name)") }
    }

    // MARK: Apps masquées

    func isHidden(_ d: Diagnosis) -> Bool { hiddenStore.isHidden(url: d.url, bundleID: d.bundleID) }

    func hide(_ ids: Set<URL>) {
        for d in scanResults where ids.contains(d.id) && !isHidden(d) { hiddenStore.hide(d) }
        selection.subtract(ids)
        hiddenApps = hiddenStore.entries
    }

    func unhide(_ ids: Set<URL>) {
        for d in scanResults where ids.contains(d.id) {
            if let e = hiddenStore.entry(url: d.url, bundleID: d.bundleID) { hiddenStore.unhide(e.id) }
        }
        hiddenApps = hiddenStore.entries
    }

    func unhide(entry id: String) {
        hiddenStore.unhide(id)
        hiddenApps = hiddenStore.entries
    }

    func unhideAll() {
        hiddenStore.unhideAll()
        hiddenApps = hiddenStore.entries
    }

    /// Ouvre Confidentialité › Gestion des apps ; repli sur le panneau Confidentialité et sécurité.
    static func openAppManagementSettings() {
        let primary = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!
        let fallback = URL(string: "x-apple.systempreferences:com.apple.preference.security")!
        if !NSWorkspace.shared.open(primary) { NSWorkspace.shared.open(fallback) }
    }

    // MARK: Scanner

    func startScan() {
        guard !isScanning else { return }
        hasScanned = true
        isScanning = true
        scanDuration = nil
        scanResults = []
        let start = Date()
        let opts = options()
        scanTask = Task {
            let scanner = AppScanner(maxConcurrency: opts.maxConcurrency, validateResources: opts.fullSignatureCheck)
            var index: [URL: Int] = [:]
            for await d in scanner.scan() {
                if let i = index[d.id] { scanResults[i] = d } else {
                    index[d.id] = scanResults.count
                    scanResults.append(d)
                }
            }
            isScanning = false
            if !Task.isCancelled { scanDuration = Date().timeIntervalSince(start) }
        }
    }

    /// Bascule sur « Réparer » avec la sélection, puis lance la réparation.
    func repairFromScan(_ ids: Set<URL>) {
        let urls = scanResults.filter { ids.contains($0.id) && !isHidden($0) }.map(\.url.standardizedFileURL)
        add(urls: urls)
        tab = .repair
        run(dryRun: false, explicitTargets: urls)
    }

    // MARK: Notification

    private static func notify(_ s: RepairSummary) {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "App Repair"
            let ok = s.repaired
            content.body = "\(ok) élément\(ok > 1 ? "s" : "") réparé\(ok > 1 ? "s" : ""), "
                + "\(s.failed) échec\(s.failed > 1 ? "s" : "")"
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
