import SwiftUI
import AppKit
import Combine
import RepairKit

/// Clés des réglages d'automatisation (partagées avec les @AppStorage des vues).
enum Prefs {
    static let watchDownloads = "watchDownloads"
    static let showMenuBarIcon = "showMenuBarIcon"

    static var watchDownloadsEnabled: Bool { UserDefaults.standard.bool(forKey: watchDownloads) }
    /// Vrai par défaut tant que l'utilisateur n'a pas choisi.
    static var menuBarIconEnabled: Bool { UserDefaults.standard.object(forKey: showMenuBarIcon) as? Bool ?? true }
}

// MARK: - Surveillance des téléchargements

extension AppModel {
    /// À appeler au lancement : démarre la surveillance et suit les changements de réglages.
    func setUpAutomation() {
        guard defaultsObserver == nil else { return }
        downloadsWatcher.onNewItems = { [weak self] urls in
            Task { @MainActor in self?.downloadsDetected(urls) }
        }
        defaultsObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshDownloadsWatcher() }
        refreshDownloadsWatcher()
    }

    /// Démarre / arrête / redirige la surveillance selon le réglage et le dossier par défaut (idempotent).
    func refreshDownloadsWatcher() {
        let wanted = (Prefs.watchDownloadsEnabled ? FileActions.configuredFolder : nil)?.standardizedFileURL
        // Comparé au dernier dossier *tenté* : un échec d'ouverture ne déclenche pas de nouvelle tentative
        // à chaque changement de UserDefaults.
        guard wanted != attemptedWatchFolder else { return }
        let wasEnabled = attemptedWatchFolder != nil
        attemptedWatchFolder = wanted
        if let wanted {
            if !downloadsWatcher.start(folder: wanted) {
                let shown = (wanted.path as NSString).abbreviatingWithTildeInPath
                flash("Impossible de surveiller \(shown) : accès refusé")
            }
            if !wasEnabled { Task { _ = await DownloadNotifier.requestAuthorization() } }
        } else {
            downloadsWatcher.stop()
        }
    }

    /// Nouveaux téléchargements : notification, ou à défaut message + ajout à la liste.
    func downloadsDetected(_ urls: [URL]) {
        for url in urls {
            Task {
                if await DownloadNotifier.post(for: url) { return }
                add(urls: [url])
                flash("Nouveau téléchargement à vérifier : \(url.lastPathComponent)")
            }
        }
    }

    /// Clic sur une notification (action ou corps) : ajoute l'élément à « Réparer » puis lance l'action.
    func handleNotification(actionID: String, path: String?) {
        guard let path else { return }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        AppDelegate.showMainWindow()
        tab = .repair
        guard FileManager.default.fileExists(atPath: url.path) else { flash("Introuvable : \(url.lastPathComponent)"); return }
        guard !isRunning else {
            add(urls: [url])
            flash("Un traitement est en cours : \(url.lastPathComponent) ajouté à la liste")
            return
        }
        add(urls: [url])
        switch DownloadNotifier.Action(rawValue: actionID) {
        case .verify: run(dryRun: true, explicitTargets: [url])
        case .repair: run(dryRun: false, explicitTargets: [url])
        case .install: install([url])
        case nil: break   // clic sur le corps : simple ajout à la liste
        }
    }

    // MARK: Dépôt dans la barre des menus

    /// Dépôt dans l'icône de la barre des menus : .dmg → installation, sinon réparation directe.
    /// Un élément dont le dernier « Vérifier » était bloqué (Gestion des apps, volume en lecture seule…) n'est pas relancé.
    func processDropped(_ urls: [URL]) {
        let all = urls.filter(\.isFileURL).map(\.standardizedFileURL)
        guard !all.isEmpty else { return }
        guard !isRunning else { flash("Un traitement est déjà en cours"); return }
        let blocked = all.filter { u in items.first { $0.id == u }.map(isPreflightBlocked) ?? false }
        if let first = blocked.first {
            lastActivity = LastActivity(name: first.lastPathComponent, kind: .blocked)
            flash("Bloqué lors de la dernière vérification : \(first.lastPathComponent)")
        }
        let todo = all.filter { !blocked.contains($0) }
        guard !todo.isEmpty else { return }
        add(urls: todo)
        let dmgs = todo.filter { $0.pathExtension.lowercased() == "dmg" }
        if !dmgs.isEmpty {
            install(dmgs)
            if dmgs.count < todo.count { flash("Les autres éléments sont dans la liste (traitez-les depuis la fenêtre)") }
        } else {
            run(dryRun: false, explicitTargets: todo)
        }
    }

    func recordActivity(_ r: RepairResult) {
        let name = items.first { $0.id == r.url }?.diagnosis.displayName ?? r.url.lastPathComponent
        let kind: LastActivity.Kind
        if r.preflight?.isBlocked == true { kind = .blocked }
        else {
            switch r.outcome {
            case .repaired: kind = .repaired
            case .alreadyOK: kind = .alreadyOK
            case .skipped: kind = .skipped
            case .wouldDo: kind = .simulated
            case .failed:
                if case .appManagementBlocked? = r.error { kind = .blocked } else { kind = .failed }
            }
        }
        lastActivity = LastActivity(name: name, kind: kind)
    }
}

// MARK: - Installation depuis un .dmg

extension AppModel {
    /// L'app existante (à remplacer) tourne-t-elle ? Recherche par bundle id, puis comparaison du chemin du bundle
    /// avec la cible (une autre copie de la même app ailleurs ne bloque pas).
    nonisolated private static func isAppRunning(_ app: URL, bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        let target = app.resolvingSymlinksInPath().standardizedFileURL
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == target
        }
    }

    /// Installe les images disque (montage, copie, réparation de la copie, démontage), une par une.
    func install(_ dmgs: [URL]) {
        guard !isRunning else { flash("Un traitement est déjà en cours"); return }
        let targets = dmgs.map(\.standardizedFileURL)
        for u in targets {
            update(u) { $0.state = .running(step: "Installation…"); $0.result = nil; $0.installed = [] }
        }
        isRunning = true
        let opts = options()
        runTask = Task {
            let installer = DMGInstaller(isRunning: { app, id in Self.isAppRunning(app, bundleID: id) })
            for dmg in targets {
                if Task.isCancelled { update(dmg) { $0.state = .idle }; continue }
                let name = dmg.deletingPathExtension().lastPathComponent
                do {
                    let res = try await installer.install(dmg: dmg, options: opts) { step in
                        Task { @MainActor in
                            self.update(dmg) { if case .running = $0.state { $0.state = .running(step: step) } }
                        }
                    }
                    let failure = res.installations.first { if case .failed = $0.repair.outcome { return true } else { return false } }
                    let repair = failure?.repair ?? res.installations.first?.repair
                    let outcome = repair?.outcome ?? .alreadyOK
                    update(dmg) {
                        $0.installed = res.installedURLs
                        $0.state = .done(outcome)
                        $0.result = RepairResult(url: dmg, outcome: outcome, fullErrorDetail: repair?.fullErrorDetail, error: repair?.error)
                    }
                    lastActivity = LastActivity(name: name, kind: failure == nil ? .installed : .failed)
                    if failure == nil, let dir = res.installedURLs.first?.deletingLastPathComponent() {
                        flash("✓ Installé dans \((dir.path as NSString).abbreviatingWithTildeInPath)")
                    }
                } catch is CancellationError {
                    update(dmg) { $0.state = .idle }
                    flash("Installation annulée : \(name)")
                } catch {
                    let message = error.localizedDescription
                    update(dmg) {
                        $0.state = .done(.failed(message))
                        $0.result = RepairResult(url: dmg, outcome: .failed(message),
                                                 fullErrorDetail: (error as? DMGInstallError)?.detail)
                    }
                    lastActivity = LastActivity(name: name, kind: .failed)
                    flash(message)
                }
            }
            isRunning = false
        }
    }
}

// MARK: - Rapport

extension AppModel {
    var hasReportContent: Bool { !items.isEmpty || !scanResults.filter { !isHidden($0) }.isEmpty }

    func makeReport() -> RunReport {
        RunReport(options: options(), items: items.map { ($0.diagnosis, $0.result) },
                  scan: scanResults.filter { !isHidden($0) })
    }
}
