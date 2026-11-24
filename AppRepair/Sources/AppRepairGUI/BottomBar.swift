import SwiftUI

/// Barre du bas partagée : contenu à gauche, gros bouton capsule d'accent à droite.
struct BottomBar<Leading: View>: View {
    let primaryTitle: String
    let enabled: Bool
    var isRunning = false
    var cancel: (() -> Void)? = nil
    let action: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: Theme.spacing) {
            leading
            Spacer(minLength: Theme.s)
            if isRunning, let cancel {
                Button("Annuler", action: cancel).buttonStyle(PrimaryCapsuleButtonStyle())
            } else {
                Button(primaryTitle, action: action)
                    .buttonStyle(PrimaryCapsuleButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!enabled)
            }
        }
        .padding(.horizontal, Theme.margin).padding(.vertical, Theme.m)
        .frame(minHeight: Theme.bottomBarHeight)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Bouton « Copier les erreurs » (échecs de réparation + problèmes du scan), masqué s'il n'y en a pas.
struct CopyErrorsButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if !model.allErrorEntries.isEmpty {
            Button { model.copyAllErrors() } label: {
                Label(model.justCopied ? "Copié" : "Copier les erreurs",
                      systemImage: model.justCopied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Copier les erreurs dans le presse-papiers")
        }
    }
}
