import SwiftUI

/// Scène Réglages (⌘,) : mêmes réglages que le popover + gestion des apps masquées.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.xl) {
                SettingsPanel(context: .window)
                hiddenAppsSection
            }
            .padding(Theme.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 460, height: 560)
    }

    private var hiddenAppsSection: some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            Text("Apps masquées").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            if model.hiddenApps.isEmpty {
                Text("Aucune app masquée").foregroundStyle(.secondary)
            } else {
                ForEach(model.hiddenApps) { e in
                    HStack {
                        VStack(alignment: .leading, spacing: Theme.xs / 2) {
                            Text(e.displayName)
                            Text(e.path).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Réafficher") { model.unhide(entry: e.id) }
                    }
                }
                Button("Tout réafficher") { model.unhideAll() }
            }
        }
    }
}
