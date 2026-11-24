import SwiftUI
import AppKit
import RepairKit

struct RepairView: View {
    @EnvironmentObject var model: AppModel

    private var okCount: Int { model.items.count - model.repairableCount }

    private var summary: String {
        if model.items.isEmpty { return "" }
        return model.preflightSummary ?? "\(model.repairableCount) à réparer · \(okCount) OK"
    }

    private var primaryTitle: String {
        let n = model.repairableCount
        return n == 0 ? "Réparer" : "Réparer \(n) élément\(n > 1 ? "s" : "")"
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if model.items.isEmpty {
                    DropZoneView()
                } else {
                    List(model.items) { item in
                        AppRow(diagnosis: item.diagnosis, item: item)
                            .listRowSeparator(.hidden)
                            .listRowInsets(Theme.rowInsets)
                            .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    if model.dropTargeted {
                        Text("Déposer pour ajouter")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, Theme.s)
                            .background(Theme.gradient)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Theme.spring, value: model.items.count)
            .animation(Theme.spring, value: model.dropTargeted)
            .dropDestination(for: URL.self, action: { urls, _ in
                model.add(urls: urls.filter(\.isFileURL)); return true
            }, isTargeted: { model.dropTargeted = $0 })

            BottomBar(primaryTitle: primaryTitle, enabled: model.repairableCount > 0,
                      isRunning: model.isRunning, cancel: { model.cancel() },
                      action: { model.run(dryRun: false) }) {
                if !summary.isEmpty { Text(summary).font(.callout).foregroundStyle(.secondary) }
                if !model.isRunning, !model.items.isEmpty {
                    Button { model.chooseFiles() } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .help("Ajouter des éléments…")
                        .accessibilityLabel("Ajouter des éléments")
                }
                if !model.isRunning {
                    Button { model.run(dryRun: true) } label: { Label("Vérifier", systemImage: "checklist") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .disabled(model.items.isEmpty)
                        .help("Prévisualiser sans rien modifier")
                    Button { model.clear() } label: { Label("Vider", systemImage: "trash") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .disabled(model.items.isEmpty)
                        .help("Vider la liste")
                }
                CopyErrorsButton()
            }
        }
    }
}
