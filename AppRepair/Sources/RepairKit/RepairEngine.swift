import Foundation

public enum PerformedAction: Sendable, Equatable {
    case removedQuarantine(files: Int)
    case signedAdHoc
    case removedQuarantineAsAdmin
    case signedAdHocAsAdmin
}

public enum RepairOutcome: Sendable, Equatable {
    case repaired([PerformedAction])
    case alreadyOK
    case skipped(String)
    case failed(String)
    case wouldDo([PlannedAction])   // dry-run
}

public struct RepairResult: Sendable, Equatable {
    public var url: URL
    public var outcome: RepairOutcome
    /// Sortie d'erreur complète de l'outil externe (non affichée par défaut ; aussi dans `RepairLog`).
    public var fullErrorDetail: String?
    /// Erreur typée en cas d'échec (ex. `.appManagementBlocked`).
    public var error: RepairError?
    /// Verdict de la vérification préalable (renseigné uniquement en dry-run).
    public var preflight: PreflightVerdict?
    public init(url: URL, outcome: RepairOutcome, fullErrorDetail: String? = nil, error: RepairError? = nil,
                preflight: PreflightVerdict? = nil) {
        self.url = url; self.outcome = outcome; self.fullErrorDetail = fullErrorDetail; self.error = error
        self.preflight = preflight
    }
}

public struct RepairSummary: Sendable, Equatable {
    public var total = 0, repaired = 0, alreadyOK = 0, skipped = 0, failed = 0, wouldDo = 0
    public init() {}
    mutating func add(_ r: RepairResult) {
        total += 1
        switch r.outcome {
        case .repaired: repaired += 1
        case .alreadyOK: alreadyOK += 1
        case .skipped: skipped += 1
        case .failed: failed += 1
        case .wouldDo: wouldDo += 1
        }
    }
}

public enum RepairEvent: Sendable {
    case diagnosed(Diagnosis)
    case started(URL, step: String)
    /// Réservé (optionnel) : progression 0…1, `nil` = indéterminée. Non émis pour l'instant.
    case progress(URL, fraction: Double?)
    case finished(RepairResult)
    case allDone(RepairSummary)
}

public struct RepairEngine: Sendable {
    public typealias Elevator = @Sendable ([[String]]) async throws -> Void

    /// Vrai si le propriétaire du chemin est l'utilisateur courant : root ne contournerait pas « Gestion des apps ».
    static func isOwnedByCurrentUser(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && st.st_uid == getuid()
    }

    private let diagnoser: Diagnoser
    private let cleaner: QuarantineCleaner
    private let signer: Signer
    private let log: RepairLog
    private let elevator: Elevator
    private let preflight: PreflightCheck

    /// `elevator` injectable pour les tests ; par défaut `PrivilegedRunner` (invite administrateur).
    public init(diagnoser: Diagnoser = Diagnoser(), cleaner: QuarantineCleaner = QuarantineCleaner(),
                signer: Signer = Signer(), log: RepairLog = .shared, elevator: Elevator? = nil,
                preflight: PreflightCheck = PreflightCheck()) {
        self.preflight = preflight
        self.diagnoser = diagnoser; self.cleaner = cleaner; self.signer = signer; self.log = log
        self.elevator = elevator ?? { commands in _ = try await PrivilegedRunner().run(commands) }
    }

    /// Flux d'événements. Annuler la Task qui consomme le flux annule le traitement.
    public func run(_ urls: [URL], options: RepairOptions = RepairOptions()) -> AsyncStream<RepairEvent> {
        AsyncStream { continuation in
            let task = Task {
                await self.execute(urls, options: options, continuation: continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Lot

    private struct Pending: Sendable {
        var url: URL
        var actions: [PlannedAction]
        var performed: [PerformedAction]
        var prefix: String   // message ajouté en cas d'échec
    }

    private enum ItemOutcome: Sendable {
        case done(RepairResult)
        case needsAdmin(Pending)
    }

    private final class BatchState: @unchecked Sendable {
        private let lock = NSLock()
        var summary = RepairSummary()
        var pending: [Pending] = []
        func record(_ r: RepairResult, _ emit: (RepairEvent) -> Void) {
            lock.lock(); summary.add(r); lock.unlock()
            emit(.finished(r))
        }
        func addPending(_ p: Pending) { lock.lock(); pending.append(p); lock.unlock() }
    }

    private func execute(_ urls: [URL], options: RepairOptions,
                         continuation: AsyncStream<RepairEvent>.Continuation) async {
        let state = BatchState()
        let emit: @Sendable (RepairEvent) -> Void = { continuation.yield($0) }
        let limit = max(1, options.maxConcurrency)

        await withTaskGroup(of: Void.self) { group in
            var iterator = urls.makeIterator()
            func launch() -> Bool {
                guard let url = iterator.next() else { return false }
                group.addTask {
                    switch await self.process(url, options: options, emit: emit) {
                    case .done(let r): state.record(r, emit)
                    case .needsAdmin(let p): state.addPending(p)
                    }
                }
                return true
            }
            for _ in 0..<limit { if !launch() { break } }
            while await group.next() != nil { _ = launch() }
        }

        if !state.pending.isEmpty {
            await runElevated(state.pending, options: options, state: state, emit: emit)
        }
        log.log(.info, "Lot terminé : \(state.summary)")
        continuation.yield(.allDone(state.summary))
    }

    // MARK: - Élément

    private func process(_ url: URL, options: RepairOptions, emit: @Sendable (RepairEvent) -> Void) async -> ItemOutcome {
        var verdict: PreflightVerdict?
        func done(_ o: RepairOutcome, detail: String? = nil, error: RepairError? = nil) -> ItemOutcome {
            .done(RepairResult(url: url, outcome: o, fullErrorDetail: detail, error: error, preflight: verdict))
        }
        if Task.isCancelled { return done(.skipped("Annulé")) }

        emit(.started(url, step: "Diagnostic"))
        let d = await diagnoser.diagnose(url, deepSignatureCheck: false,
                                        validateResources: options.fullSignatureCheck)
        emit(.diagnosed(d))
        log.log(.info, "Diagnostic \(url.path) : type=\(d.kind) quarantaine=\(d.isQuarantined) signature=\(d.signature)")

        if options.dryRun {
            let check = preflight
            verdict = await offload { check.verdict(for: d, options: options) }
        }
        if !d.exists { return done(.failed(RepairError.notFound(path: url.path).errorDescription ?? "Introuvable")) }
        let planned = d.plannedActions(for: options)
        if planned.isEmpty { return done(.alreadyOK) }
        if d.isOnReadOnlyVolume { return done(.failed(RepairError.readOnlyFileSystem(path: url.path).errorDescription ?? "")) }
        if options.dryRun { return done(.wouldDo(planned)) }

        var performed: [PerformedAction] = []
        var step = PlannedAction.removeQuarantine
        do {
            if planned.contains(.removeQuarantine) {
                step = .removeQuarantine
                emit(.started(url, step: "Retrait de la quarantaine"))
                let cleaner = self.cleaner
                let n = try await offloadThrowing { try cleaner.clean(at: url) }
                performed.append(.removedQuarantine(files: n))
                log.log(.info, "Quarantaine retirée (\(n) fichier(s)) : \(url.path)")
            }
            if Task.isCancelled { return done(.skipped("Annulé")) }
            if planned.contains(.adHocSign) {
                step = .adHocSign
                emit(.started(url, step: "Signature ad-hoc"))
                let signer = self.signer
                try await offloadThrowing { try signer.sign(url) }
                let sig = await offload { SignatureChecker.check(url, deep: false) }
                guard sig == .valid else {
                    throw RepairError.signingFailed("la signature appliquée n'est pas reconnue valide (\(sig.label)).")
                }
                performed.append(.signedAdHoc)
                log.log(.info, "Signature ad-hoc appliquée : \(url.path)")
            }
            return done(.repaired(performed))
        } catch let error as RepairError {
            let remaining = planned.filter { a in
                switch a {
                case .removeQuarantine: return step == .removeQuarantine
                case .adHocSign: return true
                }
            }
            let prefix = performed.isEmpty ? "" : "La quarantaine a été retirée, mais la suite a échoué : "
            switch error {
            case .permissionDenied:
                return .needsAdmin(Pending(url: url, actions: remaining, performed: performed, prefix: prefix))
            case .operationNotPermitted(let p):
                // Propriétaire = utilisateur : root n'y changerait rien (« Gestion des apps »), pas d'invite admin.
                let blocked = Self.isOwnedByCurrentUser(url.path)
                if !blocked && !d.isWritable {
                    return .needsAdmin(Pending(url: url, actions: remaining, performed: performed, prefix: prefix))
                }
                let typed: RepairError = (blocked || d.kind == .appBundle) ? .appManagementBlocked(path: url.path) : error
                let detail = "Operation not permitted: '\(p)'"
                log.log(.error, "EPERM \(url.path) (\(blocked ? "propriétaire = utilisateur" : "autre propriétaire")) : \(detail)")
                return done(.failed(prefix + (typed.errorDescription ?? "")), detail: detail, error: typed)
            case .toolFailure(_, let full):
                log.log(.error, "Échec \(url.path) : \(error.errorDescription ?? "")\nDétail complet :\n\(full)")
                return done(.failed(prefix + (error.errorDescription ?? "")), detail: full, error: error)
            default:
                log.log(.error, "Échec \(url.path) : \(error.errorDescription ?? "\(error)")")
                return done(.failed(prefix + (error.errorDescription ?? "\(error)")), error: error)
            }
        } catch {
            log.log(.error, "Échec \(url.path) : \(error.localizedDescription)")
            return done(.failed(error.localizedDescription))
        }
    }

    // MARK: - Élévation (un seul lot)

    private func runElevated(_ pending: [Pending], options: RepairOptions, state: BatchState,
                             emit: @Sendable (RepairEvent) -> Void) async {
        for p in pending { emit(.started(p.url, step: "Élévation administrateur (en attente)")) }
        var commands: [[String]] = []
        for p in pending {
            if p.actions.contains(.removeQuarantine) {
                commands.append(QuarantineCleaner.privilegedCommand(for: p.url.path))
            }
            if p.actions.contains(.adHocSign) { commands += Signer.privilegedCommands(for: p.url.path) }
        }
        log.log(.info, "Élévation administrateur pour \(pending.count) élément(s)")
        var failure: Error?
        do { try await elevator(commands) } catch { failure = error }

        let cancelled = (failure as? RepairError) == .adminCancelled
        let cleaner = self.cleaner
        for p in pending {
            if cancelled {
                state.record(RepairResult(url: p.url, outcome: .failed(p.prefix + RepairError.adminCancelled.errorDescription!)), emit)
                continue
            }
            var performed = p.performed
            var ok = true
            if p.actions.contains(.removeQuarantine) {
                if await offload({ cleaner.hasQuarantine(at: p.url) }) { ok = false } else { performed.append(.removedQuarantineAsAdmin) }
            }
            if ok, p.actions.contains(.adHocSign) {
                let sig = await offload { SignatureChecker.check(p.url, deep: false) }
                if sig == .valid { performed.append(.signedAdHocAsAdmin) } else { ok = false }
            }
            if ok {
                state.record(RepairResult(url: p.url, outcome: .repaired(performed)), emit)
            } else {
                var full: String?
                if case .toolFailure(_, let f)? = failure as? RepairError { full = f }
                if let full, full.contains("Operation not permitted") {
                    let typed = RepairError.appManagementBlocked(path: p.url.path)
                    log.log(.error, "Échec (admin) EPERM \(p.url.path)\nDétail complet :\n\(full)")
                    state.record(RepairResult(url: p.url, outcome: .failed(p.prefix + (typed.errorDescription ?? "")),
                                              fullErrorDetail: full, error: typed), emit)
                    continue
                }
                let detail = (failure as? LocalizedError)?.errorDescription ?? failure?.localizedDescription
                    ?? "la vérification après opération a échoué."
                log.log(.error, "Échec (admin) \(p.url.path) : \(detail)" + (full.map { "\nDétail complet :\n\($0)" } ?? ""))
                state.record(RepairResult(url: p.url, outcome: .failed(p.prefix + "Échec même avec les droits administrateur : \(detail)"),
                                          fullErrorDetail: full), emit)
            }
        }
    }
}
