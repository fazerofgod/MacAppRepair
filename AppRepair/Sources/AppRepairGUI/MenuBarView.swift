import SwiftUI
import AppKit
import RepairKit

/// Contenu de la fenêtre de l'icône de barre des menus (~300 pt) : dépôt rapide, dernier traitement, réglages rapides.
struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.watchDownloads) private var watchDownloads = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.m) {
            dropZone
            status
            Toggle("Surveiller les téléchargements", isOn: $watchDownloads)
                .toggleStyle(.checkbox)
            Divider()
            HStack {
                Button("Ouvrir App Repair") { AppDelegate.showMainWindow(open: { openWindow(id: "main") }) }
                Spacer()
                Button("Quitter") { NSApp.terminate(nil) }
            }
        }
        .padding(Theme.margin)
        .frame(width: 300)
        .onAppear { AppDelegate.openMainWindow = { openWindow(id: "main") } }
    }

    private var dropZone: some View {
        let busy = model.isRunning
        let targeted = model.menuDropTargeted
        return VStack(spacing: Theme.s) {
            if busy { ProgressView().controlSize(.small) }
            else { Image(systemName: "wand.and.stars").font(.system(size: 28)).foregroundStyle(Theme.gradient) }
            Text(busy ? "Traitement en cours…" : "Déposez une app").font(.callout.weight(.semibold))
            Text(".app répare · .dmg installe").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(targeted ? Theme.accent.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: Theme.rowRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.rowRadius)
                .strokeBorder(targeted ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.secondary.opacity(0.35)),
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: targeted ? [] : [6, 5]))
        }
        .animation(Theme.spring, value: targeted)
        .dropDestination(for: URL.self, action: { urls, _ in
            model.processDropped(urls); return true
        }, isTargeted: { model.menuDropTargeted = $0 })
        .accessibilityLabel("Zone de dépôt : déposez une app à réparer ou une image disque à installer")
    }

    @ViewBuilder private var status: some View {
        if let a = model.lastActivity {
            let (text, symbol, color) = Self.describe(a.kind)
            HStack(spacing: Theme.s) {
                StatusPill(text: text, symbol: symbol, color: color)
                Text(a.name).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
        } else {
            Text("Aucun traitement pour l'instant").font(.callout).foregroundStyle(.secondary)
        }
    }

    private static func describe(_ k: LastActivity.Kind) -> (String, String, Color) {
        switch k {
        case .repaired: return ("Réparé", "checkmark.circle.fill", .green)
        case .alreadyOK: return ("OK", "checkmark.circle.fill", .green)
        case .installed: return ("Installé", "square.and.arrow.down.fill", .green)
        case .blocked: return ("Bloqué", "lock.shield.fill", Theme.blocked)
        case .failed: return ("Erreur", "xmark.octagon.fill", .red)
        case .simulated: return ("Vérifié", "eye", Theme.accent)
        case .skipped: return ("Ignoré", "minus.circle", Theme.benign)
        }
    }
}
