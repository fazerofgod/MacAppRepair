import SwiftUI
import AppKit
import RepairKit

extension Diagnosis {
    /// Origine : agent de quarantaine + première URL d'origine.
    var originText: String {
        [quarantineAgent, whereFroms.first].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Double-clic (ouvrir) + menu contextuel, seulement quand la ligne gère elle-même ses interactions.
private struct RowInteractions: ViewModifier {
    let enabled: Bool
    let open: () -> Void
    let reveal: () -> Void
    /// Présent seulement pour une image disque (.dmg).
    var install: (() -> Void)? = nil

    func body(content: Content) -> some View {
        if enabled {
            content
                .onTapGesture(count: 2, perform: open)
                .contextMenu {
                    Button("Ouvrir", action: open)
                    Button("Afficher dans le Finder", action: reveal)
                    if let install {
                        Divider()
                        Button("Installer", action: install)
                    }
                }
        } else {
            content
        }
    }
}

/// Ligne partagée Réparer / Scanner : grande icône, nom, ligne secondaire, pastille d'état, actions au survol.
struct AppRow: View {
    let diagnosis: Diagnosis
    var item: RepairItem? = nil
    var dimmed = false
    /// Faux dans le Scanner : la List gère sélection, double-clic et menu (`contextMenu(forSelectionType:)`).
    var ownsInteractions = true
    @EnvironmentObject var model: AppModel

    private var hovered: Bool { model.hoveredRow == diagnosis.id }
    private var preflight: PreflightVerdict? { item?.result?.preflight }
    private var isBlocked: Bool {
        if case .blocked(.appManagement)? = preflight { return true }
        if case .appManagementBlocked? = item?.result?.error { return true }
        return false
    }

    private var installed: [URL] { item?.installed ?? [] }
    /// « Installer » proposé pour une image disque non encore installée et hors traitement.
    private var canInstall: Bool {
        guard diagnosis.kind == .diskImage, installed.isEmpty, item != nil, !model.isRunning else { return false }
        return true
    }
    /// Texte « Installé dans /Applications » (nil si échec de la réparation de la copie).
    private var installedText: String? {
        guard let dir = installed.first?.deletingLastPathComponent(),
              case .done(let outcome)? = item?.state else { return nil }
        if case .failed = outcome { return nil }
        return "Installé dans " + (dir.path as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        let d = diagnosis
        HStack(spacing: Theme.m) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: d.url.path))
                .resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: Theme.xs - 1) {
                Text(d.displayName).font(.body.weight(.semibold)).lineLimit(1)
                secondary.font(.caption).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: Theme.s)
            actions
            trailing
        }
        .padding(.horizontal, Theme.s).padding(.vertical, Theme.s)
        .frame(minHeight: 60)
        .background(hovered ? Color.primary.opacity(0.06) : Color.clear,
                    in: RoundedRectangle(cornerRadius: Theme.rowRadius))
        .opacity(dimmed ? 0.45 : 1)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { model.hoveredRow = d.id }
            else if model.hoveredRow == d.id { model.hoveredRow = nil }
        }
        .animation(Theme.spring, value: hovered)
        .modifier(RowInteractions(enabled: ownsInteractions, open: { model.open(d.url, name: d.displayName) },
                                  reveal: { model.reveal(d.url, name: d.displayName) },
                                  install: canInstall ? { model.install([d.url]) } : nil))
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        HStack(spacing: Theme.s) {
            if isBlocked {
                Button("Ouvrir Réglages…") { AppModel.openAppManagementSettings() }
                    .controlSize(.small)
            }
            if canInstall {
                Button("Installer") { model.install([diagnosis.url]) }
                    .controlSize(.small)
            }
            if let app = installed.first {
                Button("Ouvrir") { model.open(app, name: app.lastPathComponent) }
                    .controlSize(.small)
                iconButton("folder", help: "Afficher l'app installée dans le Finder") {
                    model.reveal(app, name: app.lastPathComponent)
                }
            }
            if let item, model.errorEntry(for: item) != nil {
                iconButton("doc.on.doc", help: "Copier l'erreur") { model.copyError(item) }
            }
            iconButton("folder", help: "Afficher dans le Finder") {
                model.reveal(diagnosis.url, name: diagnosis.displayName)
            }
        }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 22) }
            .buttonStyle(.borderless)
            .foregroundStyle(hovered ? Color.primary : Color.secondary)
            .opacity(hovered ? 1 : 0.4)
            .help(help)
            .accessibilityLabel(help)
    }

    // MARK: Ligne secondaire

    @ViewBuilder private var secondary: some View {
        let d = diagnosis
        switch item?.state ?? .idle {
        case .running(let step):
            Text(step).foregroundStyle(.secondary)
        case .done(let outcome):
            if let text = installedText { Text(text).foregroundStyle(.green) }
            else if let v = preflight { preflightText(v) } else { outcomeText(outcome) }
        case .idle:
            if let p = d.problem {
                Text(p.message).foregroundStyle(.red)
            } else {
                let planned = model.plannedActions(d).map(\.label).joined(separator: ", ")
                if !planned.isEmpty { Text("Prévu : \(planned)").foregroundStyle(.secondary) }
                else if !d.originText.isEmpty { Text(d.originText).foregroundStyle(.secondary) }
                else { Text(d.kind.label).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private func preflightText(_ v: PreflightVerdict) -> some View {
        switch v {
        case .nothingToDo: Text("Rien à faire").foregroundStyle(.green)
        case .ready(let a): Text("Va : " + a.map(\.label).joined(separator: ", ")).foregroundStyle(Theme.accent)
        case .needsPassword: Text("Un mot de passe administrateur sera demandé").foregroundStyle(.orange)
        case .blocked(.appManagement): Text("macOS protège cette app (Gestion des apps)").foregroundStyle(Theme.blocked)
        case .blocked(let b): Text(b.message).foregroundStyle(.red)
        }
    }

    @ViewBuilder private func outcomeText(_ o: RepairOutcome) -> some View {
        switch o {
        case .repaired(let acts):
            Text(acts.map(Self.describe).joined(separator: ", ")).foregroundStyle(.secondary)
        case .alreadyOK: Text("Déjà en ordre").foregroundStyle(.secondary)
        case .skipped(let why): Text("Ignoré : \(why)").foregroundStyle(.secondary)
        case .failed(let msg): Text(msg).foregroundStyle(.red)
        case .wouldDo(let acts): Text("Simulation : " + acts.map(\.label).joined(separator: ", ")).foregroundStyle(.secondary)
        }
    }

    private static func describe(_ a: PerformedAction) -> String {
        switch a {
        case .removedQuarantine(let n): return "quarantaine retirée (\(n) fichier\(n > 1 ? "s" : ""))"
        case .signedAdHoc: return "signé (ad-hoc)"
        case .removedQuarantineAsAdmin: return "quarantaine retirée (admin)"
        case .signedAdHocAsAdmin: return "signé (ad-hoc, admin)"
        }
    }

    // MARK: Pastille d'état

    @ViewBuilder private var trailing: some View {
        switch item?.state ?? .idle {
        case .running:
            HStack(spacing: Theme.s) {
                ProgressView().controlSize(.small)
                StatusPill(text: "En cours", symbol: "gearshape.2", color: Theme.accent)
            }
        case .done where installedText != nil:
            StatusPill(text: "Installé", symbol: "square.and.arrow.down.fill", color: .green)
        case .done where preflight != nil:
            preflightPill(preflight!)
        case .done(let outcome):
            switch outcome {
            case .repaired: StatusPill(text: "Réparé", symbol: "checkmark.circle.fill", color: .green)
            case .alreadyOK: StatusPill(text: "OK", symbol: "checkmark.circle.fill", color: .green)
            case .skipped: StatusPill(text: "Ignoré", symbol: "minus.circle", color: Theme.benign)
            case .failed:
                if isBlocked { StatusPill(text: "Bloqué macOS", symbol: "lock.shield.fill", color: Theme.blocked) }
                else { StatusPill(text: "Échec", symbol: "xmark.octagon.fill", color: .red) }
            case .wouldDo: StatusPill(text: "Simulation", symbol: "eye", color: Theme.accent)
            }
        case .idle:
            diagnosisPill
        }
    }

    @ViewBuilder private func preflightPill(_ v: PreflightVerdict) -> some View {
        switch v {
        case .nothingToDo: StatusPill(text: "OK", symbol: "checkmark.circle.fill", color: .green)
        case .ready: StatusPill(text: "Prêt", symbol: "checkmark.seal", color: Theme.accent)
        case .needsPassword: StatusPill(text: "Mot de passe", symbol: "key.fill", color: .orange)
        case .blocked(.appManagement): StatusPill(text: "Bloqué macOS", symbol: "lock.shield.fill", color: Theme.blocked)
        case .blocked(.readOnlyVolume): StatusPill(text: "Lecture seule", symbol: "lock.fill", color: .red)
        case .blocked(.unsealedRoot): StatusPill(text: "Bundle altéré", symbol: "exclamationmark.triangle.fill", color: .red)
        case .blocked(.notFound): StatusPill(text: "Introuvable", symbol: "questionmark.folder", color: .red)
        }
    }

    @ViewBuilder private var diagnosisPill: some View {
        let d = diagnosis
        if let p = d.problem {
            switch p {
            case .readOnlyVolume: StatusPill(text: "Lecture seule", symbol: "lock.fill", color: .red)
            case .notFound: StatusPill(text: "Introuvable", symbol: "questionmark.folder", color: .red)
            case .needsAdmin: StatusPill(text: "Droits admin", symbol: "person.badge.key", color: .red)
            case .unsealedBundleRoot: StatusPill(text: "Bundle altéré", symbol: "exclamationmark.triangle.fill", color: .red)
            }
        } else if case .invalid = d.signature {
            StatusPill(text: "Signature invalide", symbol: "seal.fill", color: .red)
        } else if d.signature == .notSigned && d.kind.isCode {
            StatusPill(text: "Non signé", symbol: "exclamationmark.triangle.fill", color: .orange)
        } else if d.isQuarantineBenign && d.isComplete {
            StatusPill(text: "Bénigne", symbol: "checkmark.shield", color: Theme.benign)
        } else if d.isQuarantined {
            StatusPill(text: "Quarantaine", symbol: "lock.fill", color: .orange)
        } else if !d.isComplete {
            StatusPill(text: "Analyse", symbol: "hourglass", color: Theme.accent)
        } else {
            StatusPill(text: "OK", symbol: "checkmark.circle.fill", color: .green)
        }
    }
}
