import SwiftUI
import AppKit
import RepairKit

struct ScannerView: View {
    @EnvironmentObject var model: AppModel

    /// Apps masquées : exclues sauf si la bascule est active (alors affichées grisées).
    private var rows: [Diagnosis] {
        let query = model.searchText.trimmingCharacters(in: CharacterSet.whitespaces)
        return model.scanResults.filter { d in
            if !query.isEmpty,
               d.displayName.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
                return false
            }
            if model.isHidden(d) { return model.showHidden }
            return !model.onlyProblems || model.needsRepair(d)
        }
    }

    private var counts: (bad: Int, ok: Int) {
        let visible = model.scanResults.filter { !model.isHidden($0) }
        let bad = visible.filter { model.needsRepair($0) }.count
        return (bad, visible.count - bad)
    }

    private func name(_ url: URL) -> String {
        model.scanResults.first { $0.id == url }?.displayName ?? url.lastPathComponent
    }

    @ViewBuilder private func rowMenu(_ ids: Set<URL>) -> some View {
        let hidden = model.scanResults.filter { ids.contains($0.id) && model.isHidden($0) }.map(\.id)
        let visible = ids.subtracting(hidden)
        if let first = ids.first, ids.count == 1 {
            Button("Ouvrir") { model.open(first, name: name(first)) }
            Button("Afficher dans le Finder") { model.reveal(first, name: name(first)) }
        }
        if !visible.isEmpty {
            Button(visible.count > 1 ? "Masquer la sélection" : "Masquer") { model.hide(visible) }
        }
        if !hidden.isEmpty {
            Button("Réafficher") { model.unhide(Set(hidden)) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.isScanning {
                ProgressView().progressViewStyle(.linear).tint(Theme.accent).controlSize(.small)
                    .padding(.horizontal, Theme.margin)
                    .transition(.opacity)
            }
            if rows.isEmpty {
                Text(model.isScanning ? "Scan en cours…" : "Aucune app à afficher")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(rows, selection: $model.selection) { d in
                    AppRow(diagnosis: d, dimmed: model.isHidden(d), ownsInteractions: false)
                        .listRowSeparator(.hidden)
                        .listRowInsets(Theme.rowInsets)
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: URL.self) { ids in
                    rowMenu(ids)
                } primaryAction: { ids in
                    for id in ids { model.open(id, name: name(id)) }
                }
            }
            let n = model.selection.count
            BottomBar(primaryTitle: "Réparer la sélection (\(n))", enabled: n > 0,
                      action: { model.repairFromScan(model.selection); model.selection = [] }) {
                CopyErrorsButton()
            }
        }
        .animation(Theme.spring, value: model.isScanning)
        .animation(Theme.spring, value: rows.count)
        .onAppear { if !model.hasScanned { model.startScan() } }
    }

    private var header: some View {
        VStack(spacing: Theme.m) {
            HStack(spacing: Theme.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Rechercher une app", text: $model.searchText).textFieldStyle(.plain)
                if !model.searchText.isEmpty {
                    Button { model.searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Effacer la recherche")
                }
            }
            .padding(.horizontal, Theme.m).padding(.vertical, Theme.s)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.rowRadius))

            HStack(spacing: Theme.s) {
                StatusPill(text: "\(counts.bad) à réparer", symbol: "exclamationmark.triangle.fill", color: .orange)
                StatusPill(text: "\(counts.ok) OK", symbol: "checkmark.circle.fill", color: .green)
                if let t = model.scanDuration {
                    StatusPill(text: "scan \(t.formatted(.number.precision(.fractionLength(1)))) s",
                               symbol: "timer", color: Theme.benign)
                }
                Spacer()
                Button { model.startScan() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .disabled(model.isScanning)
                    .help("Relancer le scan")
                    .accessibilityLabel("Relancer le scan")
            }
        }
        .padding(.horizontal, Theme.margin).padding(.top, Theme.s).padding(.bottom, Theme.m)
    }
}
