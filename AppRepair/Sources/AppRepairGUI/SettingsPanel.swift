import SwiftUI
import AppKit

/// Réglages partagés entre le popover (engrenage) et la fenêtre Réglages (⌘,).
struct SettingsPanel: View {
    enum Context { case popover, window }
    let context: Context
    @EnvironmentObject var model: AppModel
    // Les @AppStorage du modèle ne notifient pas la vue : on les relie ici aux mêmes clés.
    @AppStorage("removeQuarantine") private var removeQuarantine = true
    @AppStorage("signIfInvalid") private var signIfInvalid = true
    @AppStorage("forceSign") private var forceSign = false
    @AppStorage("fullSignatureCheck") private var fullSignatureCheck = false
    @AppStorage("maxConcurrency") private var maxConcurrency = 4
    @AppStorage("forceQuarantineRemoval") private var forceQuarantineRemoval = false
    @AppStorage(Prefs.watchDownloads) private var watchDownloads = false
    @AppStorage(Prefs.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(FileActions.defaultFolderKey) private var defaultFolder = FileActions.defaultFolderPath

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.l) {
            section("Affichage") {
                Toggle("Afficher seulement les apps à problème", isOn: $model.onlyProblems)
                Toggle("Afficher les apps masquées (\(model.hiddenApps.count))", isOn: $model.showHidden)
                    .disabled(model.hiddenApps.isEmpty)
                if context == .popover {
                    Button("Gérer les apps masquées…") {
                        model.settingsOpen = false
                        AppModel.openSettingsWindow()
                    }
                    .buttonStyle(.link)
                }
            }
            section("Dossier par défaut") {
                Text((defaultFolder as NSString).abbreviatingWithTildeInPath)
                    .font(.callout).lineLimit(1).truncationMode(.middle)
                    .help(defaultFolder)
                HStack {
                    Button("Modifier…") {
                        if let url = FileActions.pickFolder(startingAt: defaultFolder) { defaultFolder = url.path }
                    }
                    Button("Réinitialiser") { defaultFolder = FileActions.defaultFolderPath }
                        .disabled(defaultFolder == FileActions.defaultFolderPath)
                }
            }
            section("Automatisation") {
                Toggle("Surveiller les téléchargements", isOn: $watchDownloads)
                    .help("Notifie les nouvelles apps, images disque et paquets téléchargés (avec quarantaine)")
                if watchDownloads {
                    Text("Dossier surveillé : " + (defaultFolder as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(defaultFolder)
                }
                Toggle("Icône dans la barre des menus", isOn: $showMenuBarIcon)
            }
            section("Réparation") {
                Toggle("Retirer la quarantaine", isOn: $removeQuarantine)
                Toggle("Re-signer seulement si invalide", isOn: $signIfInvalid)
                Toggle("Forcer la re-signature", isOn: $forceSign)
                Toggle("Forcer le retrait de la quarantaine", isOn: $forceQuarantineRemoval)
                    .help("Même si l'app est signée ou approuvée")
                Toggle("Vérification complète de signature", isOn: $fullSignatureCheck)
                    .help("Plus lent : valide aussi toutes les ressources de chaque app.")
                Stepper("Parallélisme : \(maxConcurrency)", value: $maxConcurrency, in: 1...8)
            }
        }
        .toggleStyle(.checkbox)
        .padding(context == .popover ? Theme.margin : 0)
        .frame(width: context == .popover ? 330 : nil, alignment: .leading)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content()
        }
    }
}
